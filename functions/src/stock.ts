// Stock movements written by the billing functions. Mirrors the stock helpers
// in lib/services/client_billing.dart and stockMoveData in inventory_service.dart.
import { DocumentData, Transaction } from 'firebase-admin/firestore';
import { roundQty } from './calc';
import { Actor, FieldValue, db } from './common';

export type StockMoveType = 'sale' | 'saleEdit' | 'saleCancel' | 'returnIn' | 'returnCancel';

export async function loadSystem() {
  const d = (await db.doc('settings/system').get()).data() ?? {};
  return { inventoryEnabled: d.inventoryEnabled === true };
}

/** Reads the products whose stock may change. Call before any write in [tx]. */
export async function stockRead(tx: Transaction, ids: Iterable<string>): Promise<Map<string, DocumentData>> {
  const out = new Map<string, DocumentData>();
  for (const id of new Set(ids)) {
    const d = (await tx.get(db.doc(`products/${id}`))).data();
    if (d) out.set(id, d);
  }
  return out;
}

/** Moves stock of tracked products by [change] (+ in, − out); untracked products are skipped. */
export function stockWrite(
  tx: Transaction, actor: Actor, products: Map<string, DocumentData>, change: Map<string, number>, type: StockMoveType,
  ref: { refType: string; refId: string; refNumber: string; date?: Date },
): Record<string, number> {
  const applied: Record<string, number> = {};
  for (const [id, raw] of change) {
    const p = products.get(id);
    const q = roundQty(raw);
    if (!p || typeof p.stockQty !== 'number' || q === 0) continue;
    const next = roundQty(p.stockQty + q);
    tx.update(db.doc(`products/${id}`), { stockQty: next, stockUpdatedAt: FieldValue.serverTimestamp() });
    tx.set(db.collection('stock_moves').doc(), {
      productId: id, productCode: p.code ?? '', productName: p.name ?? '', unit: p.unit ?? '',
      type, qty: q, balanceAfter: next,
      date: ref.date ?? FieldValue.serverTimestamp(), note: '',
      refType: ref.refType, refId: ref.refId, refNumber: ref.refNumber,
      userId: actor.uid, userName: actor.name, at: FieldValue.serverTimestamp(),
    });
    applied[id] = q;
  }
  return applied;
}

export function numMap(v: unknown): Record<string, number> {
  const out: Record<string, number> = {};
  if (v && typeof v === 'object') for (const [k, n] of Object.entries(v)) if (typeof n === 'number') out[k] = n;
  return out;
}
