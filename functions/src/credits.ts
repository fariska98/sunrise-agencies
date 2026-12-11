import { HttpsError, onCall } from 'firebase-functions/v2/https';
import { ReturnInput, balanceDue, computeReturn, paymentStatus, roundQty } from './calc';
import { FieldValue, audit, db, docDate, guard, loadSettings, nextNumber, requireActor, requireAdmin, str } from './common';
import { loadSystem, numMap, stockRead, stockWrite } from './stock';

/** Admin: record a return against an invoice as a credit note (FRD §4.12). */
export const createCreditNote = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  requireAdmin(actor);
  const data = req.data ?? {};
  if (typeof data.invoiceId !== 'string' || !data.invoiceId) throw new HttpsError('invalid-argument', 'Missing invoice.');
  const reason = str(data.reason, 300);
  if (!reason) throw new HttpsError('invalid-argument', 'Enter the reason for the return.');
  if (!Array.isArray(data.returns)) throw new HttpsError('invalid-argument', 'Enter the quantity returned.');
  const inputs: ReturnInput[] = data.returns.map((r: any) => ({ line: Number(r?.line), qty: Number(r?.qty) }));
  const settings = await loadSettings();
  const system = await loadSystem();
  const date = docDate(actor, data.date);
  const invRef = db.doc(`invoices/${data.invoiceId}`);
  const cnRef = db.collection('credit_notes').doc();

  return db.runTransaction(async (tx) => {
    const inv = (await tx.get(invRef)).data();
    if (!inv) throw new HttpsError('not-found', 'Invoice not found.');
    if (inv.status !== 'active') throw new HttpsError('failed-precondition', 'This invoice is cancelled.');
    const returnedQty = numMap(inv.returnedQty);
    const credited0 = inv.creditedPaise ?? 0;
    const r = computeReturn({
      items: inv.items ?? [], extraDiscountPaise: inv.extraDiscountPaise ?? 0,
      returned: returnedQty, creditedPaise: credited0, inputs,
    });
    const n = await nextNumber(tx, 'credit', settings.creditNotePrefix, date);
    const back = new Map<string, number>();
    for (const l of r.lines) back.set(l.productId, roundQty((back.get(l.productId) ?? 0) + l.qty));
    const stock = data.restock !== false && system.inventoryEnabled ? await stockRead(tx, back.keys()) : null;

    n.commit();
    const restocked = stock
      ? stockWrite(tx, actor, stock, back, 'returnIn', { refType: 'credit_note', refId: cnRef.id, refNumber: n.number, date })
      : {};
    for (const l of r.lines) returnedQty[String(l.line)] = roundQty((returnedQty[String(l.line)] ?? 0) + l.qty);
    const credited = credited0 + r.totalPaise;
    tx.set(cnRef, {
      number: n.number, fy: n.fy, date,
      customerId: inv.customerId, customer: inv.customer ?? {},
      invoiceId: invRef.id, invoiceNumber: inv.number,
      salesmanId: inv.salesmanId, salesmanName: inv.salesmanName ?? '',
      lines: r.lines, totalPaise: r.totalPaise, reason,
      restocked: Object.keys(restocked).length > 0, restockedQty: restocked,
      status: 'active', createdBy: actor.uid, createdByName: actor.name, createdAt: FieldValue.serverTimestamp(),
    });
    tx.update(invRef, {
      creditedPaise: credited, returnedQty,
      balanceDuePaise: balanceDue(inv.grandTotalPaise, inv.amountPaidPaise ?? 0, credited),
      paymentStatus: paymentStatus(inv.grandTotalPaise, (inv.amountPaidPaise ?? 0) + credited),
      updatedAt: FieldValue.serverTimestamp(),
    });
    tx.update(db.doc(`customers/${inv.customerId}`), { ledgerNetPaise: FieldValue.increment(-r.totalPaise) });
    audit(tx, actor, 'creditnote.create', 'credit_note', cnRef.id,
      `Credit note ${n.number} for ${inv.number} (${inv.customer?.name ?? ''}): ${reason}`, null,
      { total: r.totalPaise, items: r.lines.length, restocked: Object.keys(restocked).length > 0 });
    return { id: cnRef.id, number: n.number };
  });
}));

/** Admin: cancel a credit note; the shop balance, the invoice and stock are restored. */
export const cancelCreditNote = onCall(async (req) => guard(async () => {
  const actor = await requireActor(req);
  requireAdmin(actor);
  const { id } = req.data ?? {};
  const reason = str(req.data?.reason, 300);
  if (typeof id !== 'string') throw new HttpsError('invalid-argument', 'Missing credit note.');
  if (!reason) throw new HttpsError('invalid-argument', 'Enter a reason for cancelling.');
  const system = await loadSystem();
  const ref = db.doc(`credit_notes/${id}`);

  return db.runTransaction(async (tx) => {
    const cn = (await tx.get(ref)).data();
    if (!cn) throw new HttpsError('not-found', 'Credit note not found.');
    if (cn.status !== 'active') throw new HttpsError('failed-precondition', 'Credit note is already cancelled.');
    const invRef = db.doc(`invoices/${cn.invoiceId}`);
    const inv = (await tx.get(invRef)).data();
    const restocked = new Map(Object.entries(numMap(cn.restockedQty)).map(([k, q]) => [k, -q] as [string, number]));
    const stock = system.inventoryEnabled && restocked.size ? await stockRead(tx, restocked.keys()) : null;

    if (stock) stockWrite(tx, actor, stock, restocked, 'returnCancel', { refType: 'credit_note', refId: id, refNumber: cn.number });
    tx.update(ref, {
      status: 'cancelled', cancelReason: reason, cancelledAt: FieldValue.serverTimestamp(),
      cancelledBy: actor.uid, cancelledByName: actor.name,
    });
    if (inv) {
      const returnedQty = numMap(inv.returnedQty);
      for (const l of cn.lines ?? []) {
        const left = roundQty((returnedQty[String(l.line)] ?? 0) - l.qty);
        if (left > 0) returnedQty[String(l.line)] = left;
        else delete returnedQty[String(l.line)];
      }
      const credited = Math.max(0, (inv.creditedPaise ?? 0) - cn.totalPaise);
      tx.update(invRef, {
        creditedPaise: credited, returnedQty,
        balanceDuePaise: inv.status === 'active' ? balanceDue(inv.grandTotalPaise, inv.amountPaidPaise ?? 0, credited) : 0,
        paymentStatus: paymentStatus(inv.grandTotalPaise, (inv.amountPaidPaise ?? 0) + credited),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }
    tx.update(db.doc(`customers/${cn.customerId}`), { ledgerNetPaise: FieldValue.increment(cn.totalPaise) });
    audit(tx, actor, 'creditnote.cancel', 'credit_note', id, `Cancelled credit note ${cn.number}: ${reason}`,
      { status: 'active', total: cn.totalPaise }, { status: 'cancelled', reason });
    return { id };
  });
}));
