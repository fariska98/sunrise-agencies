import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { computeLine, computeTotals, paymentStatus, qtyMilliByProduct } from './calc';
import {
  Actor, FieldValue, PAYMENT_METHODS, audit, customerSnapshot, db, docDate, guard, loadCustomer, loadProducts,
  loadSettings, money, nextNumber, parseLines, requireActor, requireAdmin, str,
} from './common';
import { loadSystem, numMap, stockRead, stockWrite } from './stock';

const hasReturns = (inv: FirebaseFirestore.DocumentData) =>
  (inv.creditedPaise ?? 0) > 0 || Object.values(numMap(inv.returnedQty)).some((q) => q > 0);

const INVOICEABLE_ORDER = ['draft', 'pending', 'confirmed', 'processing'];

async function priceBill(actor: Actor, data: Record<string, any>, rateType: 'selling' | 'wholesale', existing: Set<string>) {
  const settings = await loadSettings();
  const inputs = parseLines(data.items);
  const products = await loadProducts(inputs.map((i) => i.productId));
  const rules = { isAdmin: actor.isAdmin, maxDiscountPercent: settings.salesmanMaxDiscountPercent, allowInactive: existing };
  const items = inputs.map((i) => computeLine(products.get(i.productId)!, i, rateType, rules));
  const extraDiscount = money(data.extraDiscountPaise, 'Discount');
  if (extraDiscount > 0 && !actor.isAdmin) throw new HttpsError('permission-denied', 'Only an admin can give a bill discount.');
  const totals = computeTotals(items, extraDiscount, money(data.additionalChargesPaise, 'Additional charges'));
  return { settings, items, totals };
}

/** Generate an invoice, optionally from an order, with an optional amount received now. */
export const createInvoice = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  const data = req.data ?? {};
  const customer = await loadCustomer(data.customerId);
  const rateType = actor.isAdmin && (data.rateType === 'wholesale' || data.rateType === 'selling') ? data.rateType : customer.priceLevel;
  const { settings, items, totals } = await priceBill(actor, data, rateType, new Set());
  const system = await loadSystem();
  const received = money(data.amountReceivedPaise, 'Amount received');
  if (received > totals.grandTotalPaise) throw new HttpsError('invalid-argument', 'Amount received is more than the bill total.');
  const method = data.paymentMethod ?? 'cash';
  if (received > 0 && !PAYMENT_METHODS.includes(method)) throw new HttpsError('invalid-argument', 'Choose a payment method.');
  const date = docDate(actor, data.date);
  const orderId: string | null = typeof data.orderId === 'string' && data.orderId ? data.orderId : null;

  const invRef = db.collection('invoices').doc();
  const payRef = db.collection('payments').doc();

  return db.runTransaction(async (tx) => {
    // ---- reads ----
    let order: FirebaseFirestore.DocumentData | undefined;
    if (orderId) {
      order = (await tx.get(db.doc(`orders/${orderId}`))).data();
      if (!order) throw new HttpsError('not-found', 'Order not found.');
      if (!actor.isAdmin && order.salesmanId !== actor.uid) throw new HttpsError('permission-denied', 'Not your order.');
      if (!INVOICEABLE_ORDER.includes(order.status)) throw new HttpsError('failed-precondition', `This order is ${order.status}.`);
      if (order.customerId !== customer.ref.id) throw new HttpsError('invalid-argument', 'Shop does not match the order.');
    }
    const inv = await nextNumber(tx, 'invoice', settings.invoicePrefix, date);
    const rct = received > 0 ? await nextNumber(tx, 'receipt', settings.receiptPrefix, date) : null;
    const stock = system.inventoryEnabled ? await stockRead(tx, items.map((l) => l.productId)) : null;

    // ---- writes ----
    inv.commit();
    let stockOut: Record<string, number> | null = null;
    if (stock) {
      const change = new Map([...qtyMilliByProduct(items)].map(([id, m]) => [id, -m / 1000] as [string, number]));
      const applied = stockWrite(tx, actor, stock, change, 'sale', { refType: 'invoice', refId: invRef.id, refNumber: inv.number, date });
      stockOut = Object.fromEntries(Object.entries(applied).map(([id, q]) => [id, -q]));
    }
    const snapshot = customerSnapshot(customer.ref.id, customer.data);
    const salesmanId = order?.salesmanId ?? actor.uid;
    const salesmanName = order?.salesmanName ?? actor.name;
    tx.set(invRef, {
      number: inv.number, fy: inv.fy, date,
      orderId, orderNumber: order?.number ?? null,
      customerId: customer.ref.id, customer: snapshot,
      salesmanId, salesmanName,
      rateType, items, ...totals,
      chargesNote: str(data.chargesNote, 200),
      notes: str(data.notes, 1000),
      amountPaidPaise: received,
      balanceDuePaise: totals.grandTotalPaise - received,
      paymentStatus: paymentStatus(totals.grandTotalPaise, received),
      status: 'active', revision: 1,
      ...(stockOut ? { stockOut } : {}),
      createdBy: actor.uid, createdByName: actor.name,
      createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp(),
    });
    if (rct) {
      rct.commit();
      tx.set(payRef, {
        number: rct.number, fy: rct.fy, date,
        customerId: customer.ref.id, customer: { id: snapshot.id, code: snapshot.code, name: snapshot.name, place: snapshot.place },
        invoiceId: invRef.id, invoiceNumber: inv.number, invoiceSalesmanId: salesmanId,
        amountPaise: received, method, reference: str(data.paymentReference, 100), remarks: 'Received at billing',
        collectedById: actor.uid, collectedByName: actor.name,
        status: 'active', createdAt: FieldValue.serverTimestamp(),
      });
    }
    tx.update(customer.ref, {
      ledgerNetPaise: FieldValue.increment(totals.grandTotalPaise - received),
      lastInvoiceAt: date,
    });
    if (orderId) {
      tx.update(db.doc(`orders/${orderId}`), {
        status: 'completed', invoiceId: invRef.id, invoiceNumber: inv.number,
        updatedAt: FieldValue.serverTimestamp(), updatedBy: actor.uid,
      });
    }
    audit(tx, actor, 'invoice.create', 'invoice', invRef.id,
      `Created invoice ${inv.number} for ${snapshot.name}${order ? ` from ${order.number}` : ''}`, null,
      { grandTotal: totals.grandTotalPaise, paid: received, items: items.length });
    if (rct) {
      audit(tx, actor, 'payment.create', 'payment', payRef.id, `Receipt ${rct.number} for ${inv.number}`, null,
        { amount: received, method });
    }
    return { id: invRef.id, number: inv.number, receiptNumber: rct?.number ?? null };
  });
}));

/** Edit lines / charges of an active invoice. The previous version is kept under revisions/. */
export const updateInvoice = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  const data = req.data ?? {};
  if (typeof data.id !== 'string') throw new HttpsError('invalid-argument', 'Missing invoice.');
  const ref = db.doc(`invoices/${data.id}`);
  const current = (await ref.get()).data();
  if (!current) throw new HttpsError('not-found', 'Invoice not found.');
  const rateType = actor.isAdmin && (data.rateType === 'wholesale' || data.rateType === 'selling') ? data.rateType : current.rateType;
  const existing = new Set<string>((current.items ?? []).map((l: { productId: string }) => l.productId));
  const { items, totals } = await priceBill(actor, data, rateType, existing);
  const system = await loadSystem();

  return db.runTransaction(async (tx) => {
    const prev = (await tx.get(ref)).data();
    if (!prev) throw new HttpsError('not-found', 'Invoice not found.');
    if (!actor.isAdmin && prev.salesmanId !== actor.uid) throw new HttpsError('permission-denied', 'You can only edit your own invoices.');
    if (prev.status !== 'active') throw new HttpsError('failed-precondition', 'A cancelled invoice cannot be edited.');
    if (hasReturns(prev)) {
      throw new HttpsError('failed-precondition', 'This invoice has returns (credit notes), so it can no longer be edited.');
    }
    const oldOut = numMap(prev.stockOut);
    const newQty = qtyMilliByProduct(items);
    const stock = system.inventoryEnabled ? await stockRead(tx, [...Object.keys(oldOut), ...newQty.keys()]) : null;
    if (totals.grandTotalPaise < prev.amountPaidPaise) {
      throw new HttpsError('failed-precondition', 'The new total is less than the amount already paid. Void a payment first.');
    }
    const revision = (prev.revision ?? 1) + 1;
    tx.set(ref.collection('revisions').doc(String(prev.revision ?? 1)), {
      ...prev, revisedAt: FieldValue.serverTimestamp(), revisedBy: actor.uid, revisedByName: actor.name,
    });
    tx.update(ref, {
      rateType, items, ...totals,
      chargesNote: str(data.chargesNote, 200),
      notes: str(data.notes, 1000),
      balanceDuePaise: totals.grandTotalPaise - prev.amountPaidPaise,
      paymentStatus: paymentStatus(totals.grandTotalPaise, prev.amountPaidPaise),
      revision, updatedAt: FieldValue.serverTimestamp(), updatedBy: actor.uid, updatedByName: actor.name,
      ...(stock ? {
        stockOut: Object.fromEntries([...newQty].filter(([id]) => typeof stock.get(id)?.stockQty === 'number').map(([id, m]) => [id, m / 1000])),
      } : {}),
    });
    if (stock) {
      const ids = new Set([...Object.keys(oldOut), ...newQty.keys()]);
      const change = new Map([...ids].map((id) => [id, (oldOut[id] ?? 0) - (newQty.get(id) ?? 0) / 1000] as [string, number]));
      stockWrite(tx, actor, stock, change, 'saleEdit', { refType: 'invoice', refId: ref.id, refNumber: prev.number, date: prev.date?.toDate?.() });
    }
    tx.update(db.doc(`customers/${prev.customerId}`), {
      ledgerNetPaise: FieldValue.increment(totals.grandTotalPaise - prev.grandTotalPaise),
    });
    audit(tx, actor, 'invoice.update', 'invoice', ref.id, `Edited invoice ${prev.number} (revision ${revision})`,
      { grandTotal: prev.grandTotalPaise, discount: prev.discountPaise, charges: prev.additionalChargesPaise, items: lineSummary(prev.items) },
      { grandTotal: totals.grandTotalPaise, discount: totals.discountPaise, charges: totals.additionalChargesPaise, items: lineSummary(items) });
    return { id: ref.id, number: prev.number as string, revision };
  });
}));

/** Admin: cancel an invoice. It is kept (never deleted) and removed from the shop's balance. */
export const cancelInvoice = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  requireAdmin(actor);
  const { id } = req.data ?? {};
  const reason = str(req.data?.reason, 300);
  if (typeof id !== 'string') throw new HttpsError('invalid-argument', 'Missing invoice.');
  if (!reason) throw new HttpsError('invalid-argument', 'Enter a reason for cancelling.');
  const ref = db.doc(`invoices/${id}`);
  const system = await loadSystem();
  return db.runTransaction(async (tx) => {
    const inv = (await tx.get(ref)).data();
    if (!inv) throw new HttpsError('not-found', 'Invoice not found.');
    if (inv.status !== 'active') throw new HttpsError('failed-precondition', 'Invoice is already cancelled.');
    if (inv.amountPaidPaise > 0) {
      throw new HttpsError('failed-precondition', 'This invoice has payments. Void them first, then cancel.');
    }
    if (hasReturns(inv)) throw new HttpsError('failed-precondition', 'This invoice has credit notes. Cancel them first.');
    const out = numMap(inv.stockOut);
    const stock = system.inventoryEnabled && Object.keys(out).length ? await stockRead(tx, Object.keys(out)) : null;

    if (stock) {
      stockWrite(tx, actor, stock, new Map(Object.entries(out)), 'saleCancel', { refType: 'invoice', refId: id, refNumber: inv.number });
    }
    tx.update(ref, {
      status: 'cancelled', cancelReason: reason, cancelledAt: FieldValue.serverTimestamp(),
      cancelledBy: actor.uid, cancelledByName: actor.name, balanceDuePaise: 0, updatedAt: FieldValue.serverTimestamp(),
      ...(stock ? { stockOut: {} } : {}),
    });
    tx.update(db.doc(`customers/${inv.customerId}`), { ledgerNetPaise: FieldValue.increment(-inv.grandTotalPaise) });
    if (inv.orderId) {
      tx.update(db.doc(`orders/${inv.orderId}`), {
        status: 'confirmed', invoiceId: null, invoiceNumber: null, updatedAt: FieldValue.serverTimestamp(),
      });
    }
    audit(tx, actor, 'invoice.cancel', 'invoice', id, `Cancelled invoice ${inv.number}: ${reason}`,
      { status: 'active', grandTotal: inv.grandTotalPaise }, { status: 'cancelled', reason });
    return { id };
  });
}));

function lineSummary(items: Array<{ code: string; qty: number; ratePaise: number; discountPercent: number }> = []) {
  return items.map((l) => `${l.code} × ${l.qty} @ ${l.ratePaise}${l.discountPercent ? ` −${l.discountPercent}%` : ''}`);
}
