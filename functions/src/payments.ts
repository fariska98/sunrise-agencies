import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { balanceDue, paymentStatus } from './calc';
import {
  FieldValue, PAYMENT_METHODS, audit, db, docDate, guard, loadCustomer, loadSettings, money, nextNumber,
  requireActor, requireAdmin, str,
} from './common';

/** Record a payment against one invoice, or "on account" (no invoice) for the shop. */
export const recordPayment = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  const data = req.data ?? {};
  const amount = money(data.amountPaise, 'Amount', { optional: false });
  if (amount <= 0) throw new HttpsError('invalid-argument', 'Amount must be more than zero.');
  if (!PAYMENT_METHODS.includes(data.method)) throw new HttpsError('invalid-argument', 'Choose a payment method.');
  if ((data.method === 'cheque' || data.method === 'bank') && !str(data.reference)) {
    throw new HttpsError('invalid-argument', 'Enter the cheque / transaction reference.');
  }
  const customer = await loadCustomer(data.customerId, { mustBeActive: false });
  const settings = await loadSettings();
  const date = docDate(actor, data.date);
  const invoiceId: string | null = typeof data.invoiceId === 'string' && data.invoiceId ? data.invoiceId : null;
  const payRef = db.collection('payments').doc();

  return db.runTransaction(async (tx) => {
    let inv: FirebaseFirestore.DocumentData | undefined;
    const invRef = invoiceId ? db.doc(`invoices/${invoiceId}`) : null;
    if (invRef) {
      inv = (await tx.get(invRef)).data();
      if (!inv) throw new HttpsError('not-found', 'Invoice not found.');
      if (inv.customerId !== customer.ref.id) throw new HttpsError('invalid-argument', 'Invoice belongs to another shop.');
      if (inv.status !== 'active') throw new HttpsError('failed-precondition', 'Invoice is cancelled.');
      if (!actor.isAdmin && inv.salesmanId !== actor.uid) {
        throw new HttpsError('permission-denied', 'Record this as an on-account payment, or ask the admin.');
      }
      if (amount > inv.balanceDuePaise) throw new HttpsError('invalid-argument', 'Amount is more than the invoice balance.');
    }
    const rct = await nextNumber(tx, 'receipt', settings.receiptPrefix, date);

    rct.commit();
    tx.set(payRef, {
      number: rct.number, fy: rct.fy, date,
      customerId: customer.ref.id,
      customer: { id: customer.ref.id, code: customer.data.code ?? '', name: customer.data.shopName ?? '', place: customer.data.place ?? '' },
      invoiceId, invoiceNumber: inv?.number ?? null, invoiceSalesmanId: inv?.salesmanId ?? null,
      amountPaise: amount, method: data.method, reference: str(data.reference, 100), remarks: str(data.remarks, 300),
      collectedById: actor.uid, collectedByName: actor.name,
      status: 'active', createdAt: FieldValue.serverTimestamp(),
    });
    if (invRef && inv) {
      const paid = inv.amountPaidPaise + amount;
      const credited = inv.creditedPaise ?? 0;
      tx.update(invRef, {
        amountPaidPaise: paid,
        balanceDuePaise: balanceDue(inv.grandTotalPaise, paid, credited),
        paymentStatus: paymentStatus(inv.grandTotalPaise, paid + credited),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    tx.update(customer.ref, { ledgerNetPaise: FieldValue.increment(-amount), lastPaymentAt: date });
    audit(tx, actor, 'payment.create', 'payment', payRef.id,
      `Receipt ${rct.number}: ${customer.data.shopName}${inv ? ` against ${inv.number}` : ' (on account)'}`,
      null, { amount, method: data.method, invoice: inv?.number ?? null });
    return { id: payRef.id, number: rct.number };
  });
}));

/** Admin: void a wrong payment. The record is kept with its reason; balances are restored. */
export const voidPayment = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  requireAdmin(actor);
  const { id } = req.data ?? {};
  const reason = str(req.data?.reason, 300);
  if (typeof id !== 'string') throw new HttpsError('invalid-argument', 'Missing payment.');
  if (!reason) throw new HttpsError('invalid-argument', 'Enter a reason.');
  const ref = db.doc(`payments/${id}`);
  return db.runTransaction(async (tx) => {
    const p = (await tx.get(ref)).data();
    if (!p) throw new HttpsError('not-found', 'Payment not found.');
    if (p.status !== 'active') throw new HttpsError('failed-precondition', 'Payment is already void.');
    const invRef = p.invoiceId ? db.doc(`invoices/${p.invoiceId}`) : null;
    const inv = invRef ? (await tx.get(invRef)).data() : undefined;

    tx.update(ref, {
      status: 'void', voidReason: reason, voidedAt: FieldValue.serverTimestamp(), voidedBy: actor.uid, voidedByName: actor.name,
    });
    if (invRef && inv) {
      const paid = Math.max(0, inv.amountPaidPaise - p.amountPaise);
      const credited = inv.creditedPaise ?? 0;
      tx.update(invRef, {
        amountPaidPaise: paid,
        balanceDuePaise: inv.status === 'active' ? balanceDue(inv.grandTotalPaise, paid, credited) : 0,
        paymentStatus: paymentStatus(inv.grandTotalPaise, paid + credited),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    tx.update(db.doc(`customers/${p.customerId}`), { ledgerNetPaise: FieldValue.increment(p.amountPaise) });
    audit(tx, actor, 'payment.void', 'payment', id, `Voided receipt ${p.number}: ${reason}`,
      { status: 'active', amount: p.amountPaise }, { status: 'void', reason });
    return { id };
  });
}));
