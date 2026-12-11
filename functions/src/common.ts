import { getApps, initializeApp } from 'firebase-admin/app';
import { DocumentReference, FieldValue, getFirestore, Transaction } from 'firebase-admin/firestore';
import { CallableRequest, HttpsError } from 'firebase-functions/v2/https';
import { CalcError, LIMITS, LineInput, ProductInfo, RateType, documentNumber, financialYear } from './calc';

if (!getApps().length) initializeApp();
export const db = getFirestore();
export { FieldValue };

export interface Actor {
  uid: string;
  name: string;
  role: 'admin' | 'salesman';
  isAdmin: boolean;
}

/** Signed-in, active staff member, or throws. */
export async function requireActor(req: CallableRequest): Promise<Actor> {
  if (!req.auth) throw new HttpsError('unauthenticated', 'Please sign in.');
  const snap = await db.doc(`users/${req.auth.uid}`).get();
  const d = snap.data();
  if (!d || d.active !== true) throw new HttpsError('permission-denied', 'Your account is not active.');
  const role = d.role === 'admin' ? 'admin' : 'salesman';
  return { uid: req.auth.uid, name: d.name ?? '', role, isAdmin: role === 'admin' };
}

export function requireAdmin(a: Actor) {
  if (!a.isAdmin) throw new HttpsError('permission-denied', 'Only an admin can do this.');
}

export interface BillingSettings {
  invoicePrefix: string;
  orderPrefix: string;
  receiptPrefix: string;
  creditNotePrefix: string;
  salesmanMaxDiscountPercent: number;
}

export async function loadSettings(): Promise<BillingSettings> {
  const d = (await db.doc('settings/company').get()).data() ?? {};
  const pct = Number(d.salesmanMaxDiscountPercent);
  return {
    invoicePrefix: str(d.invoicePrefix) || 'INV',
    orderPrefix: str(d.orderPrefix) || 'ORD',
    receiptPrefix: str(d.receiptPrefix) || 'RCT',
    creditNotePrefix: str(d.creditNotePrefix) || 'CN',
    salesmanMaxDiscountPercent: Number.isFinite(pct) && pct >= 0 && pct <= 100 ? pct : 0,
  };
}

/** Reads and advances a per-financial-year counter inside [tx]. Call before any tx write. */
export async function nextNumber(tx: Transaction, kind: 'invoice' | 'order' | 'receipt' | 'credit', prefix: string, date: Date) {
  const fy = financialYear(date);
  const ref = db.doc(`counters/${kind}-${fy}`);
  const next = ((await tx.get(ref)).data()?.next as number | undefined) ?? 1;
  return { fy, seq: next, number: documentNumber(prefix, fy, next), commit: () => tx.set(ref, { next: next + 1 }) };
}

export function audit(
  tx: Transaction,
  actor: Actor,
  action: string,
  entityType: string,
  entityId: string,
  summary: string,
  before: Record<string, unknown> | null = null,
  after: Record<string, unknown> | null = null,
) {
  tx.set(db.collection('audit_logs').doc(), {
    action, entityType, entityId, summary, before, after,
    userId: actor.uid, userName: actor.name, userRole: actor.role,
    at: FieldValue.serverTimestamp(),
  });
}

export function customerSnapshot(id: string, c: FirebaseFirestore.DocumentData) {
  return {
    id,
    code: c.code ?? '',
    name: c.shopName ?? '',
    owner: c.ownerName ?? '',
    phone: c.phone ?? '',
    address: c.address ?? '',
    place: c.place ?? '',
  };
}

export async function loadCustomer(id: unknown, { mustBeActive = true } = {}) {
  if (typeof id !== 'string' || !id) throw new HttpsError('invalid-argument', 'Select a shop.');
  const snap = await db.doc(`customers/${id}`).get();
  const c = snap.data();
  if (!c) throw new HttpsError('not-found', 'Shop not found.');
  if (mustBeActive && c.active === false) throw new HttpsError('failed-precondition', `${c.shopName} is inactive.`);
  return { ref: snap.ref as DocumentReference, data: c, priceLevel: (c.priceLevel === 'wholesale' ? 'wholesale' : 'selling') as RateType };
}

export function parseLines(items: unknown): LineInput[] {
  if (!Array.isArray(items) || items.length === 0) throw new HttpsError('invalid-argument', 'Add at least one product.');
  if (items.length > LIMITS.maxLines) throw new HttpsError('invalid-argument', `At most ${LIMITS.maxLines} lines.`);
  return items.map((i) => {
    if (!i || typeof i.productId !== 'string') throw new HttpsError('invalid-argument', 'Invalid product line.');
    return {
      productId: i.productId,
      qty: Number(i.qty),
      discountPercent: i.discountPercent == null ? 0 : Number(i.discountPercent),
      ratePaise: i.ratePaise == null ? null : Number(i.ratePaise),
    };
  });
}

export async function loadProducts(ids: string[]): Promise<Map<string, ProductInfo>> {
  const unique = [...new Set(ids)];
  const snaps = await db.getAll(...unique.map((id) => db.doc(`products/${id}`)));
  const map = new Map<string, ProductInfo>();
  for (const s of snaps) {
    const d = s.data();
    if (!d) throw new HttpsError('not-found', 'A product on this bill no longer exists.');
    map.set(s.id, {
      id: s.id,
      code: d.code ?? '',
      name: d.name ?? '',
      unit: d.unit ?? 'Piece',
      sellingRatePaise: d.sellingRatePaise ?? 0,
      wholesaleRatePaise: d.wholesaleRatePaise ?? 0,
      minSellingRatePaise: d.minSellingRatePaise ?? null,
      active: d.active !== false,
    });
  }
  return map;
}

export function money(v: unknown, label: string, { optional = true } = {}): number {
  if (v == null || v === '') {
    if (optional) return 0;
    throw new HttpsError('invalid-argument', `${label} is required.`);
  }
  const n = Number(v);
  if (!Number.isInteger(n) || n < 0) throw new HttpsError('invalid-argument', `${label} is not a valid amount.`);
  return n;
}

export function str(v: unknown, max = 500): string {
  return typeof v === 'string' ? v.trim().slice(0, max) : '';
}

/** Admins may set a document date; everyone else gets "now". */
export function docDate(actor: Actor, v: unknown): Date {
  if (!actor.isAdmin || v == null || v === '') return new Date();
  const d = new Date(String(v));
  if (Number.isNaN(d.getTime())) throw new HttpsError('invalid-argument', 'Invalid date.');
  if (d.getTime() > Date.now() + 24 * 3600 * 1000) throw new HttpsError('invalid-argument', 'Date cannot be in the future.');
  return d;
}

/** Converts calculation errors into user-facing callable errors. */
export async function guard<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    if (e instanceof CalcError) throw new HttpsError('invalid-argument', e.message);
    throw e;
  }
}

export const PAYMENT_METHODS = ['cash', 'upi', 'bank', 'cheque', 'other'] as const;
