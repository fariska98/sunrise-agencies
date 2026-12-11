import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { computeLine, computeTotals } from './calc';
import {
  FieldValue, audit, customerSnapshot, db, guard, loadCustomer, loadProducts, loadSettings, nextNumber,
  parseLines, requireActor, str,
} from './common';

export const ORDER_STATUSES = ['draft', 'pending', 'confirmed', 'processing', 'completed', 'cancelled'] as const;
type OrderStatus = (typeof ORDER_STATUSES)[number];

/** Statuses in which the order's lines can still be changed. */
const EDITABLE: Record<'admin' | 'salesman', OrderStatus[]> = {
  admin: ['draft', 'pending', 'confirmed'],
  salesman: ['draft', 'pending'],
};

/** Create (no id) or edit an order. Totals are always computed here. */
export const saveOrder = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  const data = req.data ?? {};
  const id: string | undefined = data.id || undefined;
  const status: OrderStatus = data.status ?? 'pending';
  const allowed: OrderStatus[] = actor.isAdmin ? ['draft', 'pending', 'confirmed'] : ['draft', 'pending'];
  if (!allowed.includes(status)) throw new HttpsError('invalid-argument', `Cannot save an order as ${status}.`);

  const [settings, customer] = await Promise.all([loadSettings(), loadCustomer(data.customerId)]);
  const rateType = actor.isAdmin && (data.rateType === 'wholesale' || data.rateType === 'selling') ? data.rateType : customer.priceLevel;
  const inputs = parseLines(data.items);

  const ref = id ? db.doc(`orders/${id}`) : db.collection('orders').doc();
  let existingIds = new Set<string>();
  if (id) {
    const prev = (await ref.get()).data();
    if (!prev) throw new HttpsError('not-found', 'Order not found.');
    existingIds = new Set((prev.items ?? []).map((l: { productId: string }) => l.productId));
  }

  const products = await loadProducts(inputs.map((i) => i.productId));
  const rules = { isAdmin: actor.isAdmin, maxDiscountPercent: settings.salesmanMaxDiscountPercent, allowInactive: existingIds };
  const items = inputs.map((i) => computeLine(products.get(i.productId)!, i, rateType, rules));
  const totals = computeTotals(items);
  const body = {
    customerId: customer.ref.id,
    customer: customerSnapshot(customer.ref.id, customer.data),
    rateType,
    items,
    subtotalPaise: totals.subtotalPaise,
    discountPaise: totals.discountPaise,
    totalPaise: totals.grandTotalPaise,
    notes: str(data.notes, 1000),
    status,
  };

  return db.runTransaction(async (tx) => {
    if (!id) {
      const now = new Date();
      const n = await nextNumber(tx, 'order', settings.orderPrefix, now);
      n.commit();
      tx.set(ref, {
        ...body, number: n.number, fy: n.fy, date: now,
        salesmanId: actor.uid, salesmanName: actor.name, invoiceId: null,
        createdAt: FieldValue.serverTimestamp(), updatedAt: FieldValue.serverTimestamp(),
      });
      audit(tx, actor, 'order.create', 'order', ref.id, `Created order ${n.number} for ${body.customer.name}`, null,
        { total: body.totalPaise, items: items.length, status });
      return { id: ref.id, number: n.number };
    }
    const prev = (await tx.get(ref)).data()!;
    if (!actor.isAdmin && prev.salesmanId !== actor.uid) throw new HttpsError('permission-denied', 'You can only edit your own orders.');
    if (!EDITABLE[actor.role].includes(prev.status)) {
      throw new HttpsError('failed-precondition', `A ${prev.status} order can no longer be edited.`);
    }
    tx.update(ref, { ...body, updatedAt: FieldValue.serverTimestamp(), updatedBy: actor.uid });
    audit(tx, actor, 'order.update', 'order', ref.id, `Edited order ${prev.number}`,
      { total: prev.totalPaise, items: prev.items?.length, status: prev.status, customerId: prev.customerId },
      { total: body.totalPaise, items: items.length, status, customerId: body.customerId });
    return { id: ref.id, number: prev.number as string };
  });
}));

/** Status transitions. "completed" only happens through invoicing. */
export const setOrderStatus = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  const { id, status } = req.data ?? {};
  if (typeof id !== 'string' || !ORDER_STATUSES.includes(status) || status === 'completed') {
    throw new HttpsError('invalid-argument', 'Invalid status change.');
  }
  const ref = db.doc(`orders/${id}`);
  return db.runTransaction(async (tx) => {
    const o = (await tx.get(ref)).data();
    if (!o) throw new HttpsError('not-found', 'Order not found.');
    if (o.status === 'completed' || o.status === 'cancelled') {
      throw new HttpsError('failed-precondition', `This order is already ${o.status}.`);
    }
    if (!actor.isAdmin) {
      const ok = o.salesmanId === actor.uid &&
        ((o.status === 'draft' && status === 'pending') ||
         (['draft', 'pending'].includes(o.status) && status === 'cancelled'));
      if (!ok) throw new HttpsError('permission-denied', 'You cannot make this change.');
    }
    tx.update(ref, { status, updatedAt: FieldValue.serverTimestamp(), updatedBy: actor.uid });
    audit(tx, actor, status === 'cancelled' ? 'order.cancel' : 'order.status', 'order', id,
      `Order ${o.number}: ${o.status} → ${status}`, { status: o.status }, { status });
    return { id, status };
  });
}));
