// End-to-end billing flow against the emulators (auth, firestore, functions).
// Run with `npm test` from functions/ (wraps firebase emulators:exec). Skipped without emulators.
import assert from 'node:assert/strict';
import { after, before, describe, it } from 'node:test';
import { deleteApp as deleteAdminApp, initializeApp as initAdmin } from 'firebase-admin/app';
import { getAuth as adminAuth } from 'firebase-admin/auth';
import { getFirestore as adminDb } from 'firebase-admin/firestore';
import { FirebaseApp, deleteApp, initializeApp } from 'firebase/app';
import { connectAuthEmulator, getAuth, signInWithEmailAndPassword } from 'firebase/auth';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'firebase/functions';
import { financialYear } from '../src/calc';

const PROJECT = process.env.GCLOUD_PROJECT || 'demo-sunrise';
const enabled = !!process.env.FIRESTORE_EMULATOR_HOST && !!process.env.FIREBASE_AUTH_EMULATOR_HOST;
const FY = financialYear(new Date());

const admin = initAdmin({ projectId: PROJECT }, 'int-admin');
const db = adminDb(admin);
const apps: FirebaseApp[] = [];

type Caller = <T = any>(name: string, data: unknown) => Promise<T>;

async function signedInCaller(email: string): Promise<Caller> {
  const app = initializeApp({ projectId: PROJECT, apiKey: 'fake-key', authDomain: 'localhost' }, email);
  apps.push(app);
  const auth = getAuth(app);
  connectAuthEmulator(auth, `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`, { disableWarnings: true });
  await signInWithEmailAndPassword(auth, email, 'secret123');
  const fns = getFunctions(app, 'asia-south1');
  connectFunctionsEmulator(fns, '127.0.0.1', 5001);
  return async (name, data) => (await httpsCallable(fns, name)(data)).data as any;
}

async function rejects(p: Promise<unknown>, code: string, text?: string) {
  await assert.rejects(p, (e: any) => {
    assert.equal(e.code, `functions/${code}`, e.message);
    if (text) assert.match(e.message, new RegExp(text, 'i'));
    return true;
  });
}

const ledger = async () => (await db.doc('customers/c1').get()).data()!.ledgerNetPaise ?? 0;

describe('billing flow', { skip: !enabled && 'emulators not running' }, () => {
  let A: Caller, S: Caller, S2: Caller;
  let orderId = '', invoiceId = '', firstReceipt = '';

  before(async () => {
    const auth = adminAuth(admin);
    const users: Array<[string, string, string]> = [['admin', 'admin', 'Owner'], ['ravi', 'salesman', 'Ravi'], ['anu', 'salesman', 'Anu']];
    for (const [uid, role, name] of users) {
      await auth.createUser({ uid, email: `${uid}@test.local`, password: 'secret123' }).catch(() => undefined);
      await db.doc(`users/${uid}`).set({ name, role, active: true });
    }
    await db.doc('settings/company').set({ salesmanMaxDiscountPercent: 10, invoicePrefix: 'INV' });
    await db.doc('products/bolt').set({ code: 'SA0001', name: 'Bolt', unit: 'Piece', sellingRatePaise: 1250, wholesaleRatePaise: 1100, minSellingRatePaise: 1000, active: true });
    await db.doc('products/wire').set({ code: 'SA0002', name: 'Wire', unit: 'Metre', sellingRatePaise: 3333, wholesaleRatePaise: 3000, active: true });
    await db.doc('products/old').set({ code: 'SA0003', name: 'Old', unit: 'Piece', sellingRatePaise: 500, wholesaleRatePaise: 450, active: false });
    await db.doc('customers/c1').set({ code: 'SHP-0001', shopName: 'Kumar Hardware', place: 'Kochi', active: true, priceLevel: 'selling' });
    await db.doc('customers/c2').set({ code: 'SHP-0002', shopName: 'Big Builders', place: 'Thrissur', active: true, priceLevel: 'wholesale' });
    [A, S, S2] = await Promise.all([signedInCaller('admin@test.local'), signedInCaller('ravi@test.local'), signedInCaller('anu@test.local')]);
  });

  after(async () => {
    await Promise.all(apps.map((a) => deleteApp(a)));
    await deleteAdminApp(admin);
  });

  it('salesman creates an order; totals and number come from the server', async () => {
    const r = await S<{ id: string; number: string }>('saveOrder', {
      customerId: 'c1', status: 'pending',
      items: [{ productId: 'bolt', qty: 4, discountPercent: 5 }, { productId: 'wire', qty: 2.5 }],
    });
    orderId = r.id;
    assert.equal(r.number, `ORD/${FY}/0001`);
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    // bolt 4×1250=5000 −5% (250) ; wire 2.5×3333=8333 → 13333 − 250 = 13083
    assert.equal(o.subtotalPaise, 13333);
    assert.equal(o.discountPaise, 250);
    assert.equal(o.totalPaise, 13083);
    assert.equal(o.salesmanId, 'ravi');
    assert.equal(o.customer.name, 'Kumar Hardware');
  });

  it('enforces the salesman discount limit, minimum rate, rate lock and inactive products', async () => {
    await rejects(S('saveOrder', { customerId: 'c1', items: [{ productId: 'bolt', qty: 1, discountPercent: 15 }] }), 'invalid-argument', 'exceeds');
    await rejects(S('saveOrder', { customerId: 'c1', items: [{ productId: 'bolt', qty: 1, ratePaise: 1 }] }), 'invalid-argument', 'admin');
    await rejects(S('saveOrder', { customerId: 'c1', items: [{ productId: 'old', qty: 1 }] }), 'invalid-argument', 'inactive');
    await db.doc('products/bolt').update({ minSellingRatePaise: 1200 });
    await rejects(S('saveOrder', { customerId: 'c1', items: [{ productId: 'bolt', qty: 1, discountPercent: 5 }] }), 'invalid-argument', 'minimum');
    await db.doc('products/bolt').update({ minSellingRatePaise: 1000 });
    await rejects(S('saveOrder', { customerId: 'c1', status: 'confirmed', items: [{ productId: 'bolt', qty: 1 }] }), 'invalid-argument');
  });

  it('wholesale shops get wholesale rates; admin may override', async () => {
    const r = await S<{ id: string }>('saveOrder', { customerId: 'c2', items: [{ productId: 'bolt', qty: 10 }] });
    assert.equal((await db.doc(`orders/${r.id}`).get()).data()!.totalPaise, 11000);
    const a = await A<{ id: string }>('saveOrder', { customerId: 'c2', items: [{ productId: 'bolt', qty: 1, ratePaise: 999, discountPercent: 50 }] });
    assert.equal((await db.doc(`orders/${a.id}`).get()).data()!.totalPaise, 499); // 999 − round(499.5)
  });

  it('another salesman cannot touch the order', async () => {
    await rejects(S2('saveOrder', { id: orderId, customerId: 'c1', items: [{ productId: 'bolt', qty: 1 }] }), 'permission-denied');
    await rejects(S2('setOrderStatus', { id: orderId, status: 'cancelled' }), 'permission-denied');
    await rejects(S2('createInvoice', { orderId, customerId: 'c1', items: [{ productId: 'bolt', qty: 1 }] }), 'permission-denied');
  });

  it('converts the order to an invoice with cash received', async () => {
    const r = await S<{ id: string; number: string; receiptNumber: string }>('createInvoice', {
      orderId, customerId: 'c1', amountReceivedPaise: 3083, paymentMethod: 'cash',
      items: [{ productId: 'bolt', qty: 4, discountPercent: 5 }, { productId: 'wire', qty: 2.5 }],
    });
    invoiceId = r.id;
    assert.equal(r.number, `INV/${FY}/0001`);
    assert.equal(r.receiptNumber, `RCT/${FY}/0001`);
    const inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.grandTotalPaise, 13083);
    assert.equal(inv.amountPaidPaise, 3083);
    assert.equal(inv.balanceDuePaise, 10000);
    assert.equal(inv.paymentStatus, 'partial');
    assert.equal(inv.orderNumber, `ORD/${FY}/0001`);
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    assert.equal(o.status, 'completed');
    assert.equal(o.invoiceId, invoiceId);
    assert.equal(await ledger(), 10000);
    const pay = await db.collection('payments').where('invoiceId', '==', invoiceId).get();
    assert.equal(pay.size, 1);
    firstReceipt = pay.docs[0].id;
    await rejects(S('createInvoice', { orderId, customerId: 'c1', items: [{ productId: 'bolt', qty: 1 }] }), 'failed-precondition');
  });

  it('only admin gives a bill discount; charges are added', async () => {
    await rejects(S('createInvoice', { customerId: 'c1', extraDiscountPaise: 100, items: [{ productId: 'bolt', qty: 1 }] }), 'permission-denied');
    await rejects(S('createInvoice', { customerId: 'c1', amountReceivedPaise: 999999, items: [{ productId: 'bolt', qty: 1 }] }), 'invalid-argument');
  });

  it('editing keeps a revision and moves the shop balance', async () => {
    const r = await S<{ revision: number }>('updateInvoice', {
      id: invoiceId, additionalChargesPaise: 2000, chargesNote: 'Transport',
      items: [{ productId: 'bolt', qty: 4, discountPercent: 5 }, { productId: 'wire', qty: 2.5 }],
    });
    assert.equal(r.revision, 2);
    const inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.grandTotalPaise, 15083);
    assert.equal(inv.balanceDuePaise, 12000);
    assert.equal((await db.doc(`invoices/${invoiceId}/revisions/1`).get()).data()!.grandTotalPaise, 13083);
    assert.equal(await ledger(), 12000);
    await rejects(S('updateInvoice', { id: invoiceId, items: [{ productId: 'bolt', qty: 1 }] }), 'failed-precondition', 'already paid');
  });

  it('records payments, never more than the balance', async () => {
    await rejects(S('recordPayment', { customerId: 'c1', invoiceId, amountPaise: 12001, method: 'cash' }), 'invalid-argument', 'balance');
    await rejects(S('recordPayment', { customerId: 'c1', invoiceId, amountPaise: 100, method: 'cheque' }), 'invalid-argument', 'reference');
    await rejects(S2('recordPayment', { customerId: 'c1', invoiceId, amountPaise: 100, method: 'cash' }), 'permission-denied');
    const r = await S<{ number: string }>('recordPayment', { customerId: 'c1', invoiceId, amountPaise: 12000, method: 'upi', reference: 'UPI123' });
    assert.equal(r.number, `RCT/${FY}/0002`);
    const inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.paymentStatus, 'paid');
    assert.equal(inv.balanceDuePaise, 0);
    assert.equal(await ledger(), 0);
    // On-account payment by another salesman: allowed, shop goes into credit.
    await S2('recordPayment', { customerId: 'c1', amountPaise: 500, method: 'cash' });
    assert.equal(await ledger(), -500);
  });

  it('admin voids payments and cancels the invoice; the order reopens', async () => {
    await rejects(S('cancelInvoice', { id: invoiceId, reason: 'x' }), 'permission-denied');
    await rejects(A('cancelInvoice', { id: invoiceId, reason: 'Wrong shop' }), 'failed-precondition', 'payments');
    await rejects(S('voidPayment', { id: firstReceipt, reason: 'x' }), 'permission-denied');
    for (const p of (await db.collection('payments').where('invoiceId', '==', invoiceId).get()).docs) {
      await A('voidPayment', { id: p.id, reason: 'Entered by mistake' });
    }
    let inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.amountPaidPaise, 0);
    assert.equal(inv.paymentStatus, 'unpaid');
    assert.equal(await ledger(), 15083 - 500);
    await A('cancelInvoice', { id: invoiceId, reason: 'Wrong shop' });
    inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.status, 'cancelled');
    assert.equal(await ledger(), -500);
    const o = (await db.doc(`orders/${orderId}`).get()).data()!;
    assert.equal(o.status, 'confirmed');
    assert.equal(o.invoiceId, null);
    await rejects(S('updateInvoice', { id: invoiceId, items: [{ productId: 'bolt', qty: 1 }] }), 'failed-precondition');
  });

  it('writes an audit trail for every step', async () => {
    const logs = await db.collection('audit_logs').get();
    const actions = new Set(logs.docs.map((d) => d.data().action));
    for (const a of ['order.create', 'invoice.create', 'invoice.update', 'payment.create', 'payment.void', 'invoice.cancel']) {
      assert.ok(actions.has(a), `missing ${a}`);
    }
  });

  it('salesman status changes are limited', async () => {
    const r = await S<{ id: string }>('saveOrder', { customerId: 'c1', status: 'draft', items: [{ productId: 'bolt', qty: 1 }] });
    await S('setOrderStatus', { id: r.id, status: 'pending' });
    await rejects(S('setOrderStatus', { id: r.id, status: 'confirmed' }), 'permission-denied');
    await A('setOrderStatus', { id: r.id, status: 'confirmed' });
    await rejects(S('saveOrder', { id: r.id, customerId: 'c1', items: [{ productId: 'bolt', qty: 2 }] }), 'failed-precondition');
    await rejects(A('setOrderStatus', { id: r.id, status: 'completed' }), 'invalid-argument');
  });
});

describe('inventory and returns', { skip: !enabled && 'emulators not running' }, () => {
  let A: Caller, S: Caller;
  let invoiceId = '', creditId = '';
  const stock = async (id: string) => (await db.doc(`products/${id}`).get()).data()!.stockQty;
  const bal = async () => (await db.doc('customers/c3').get()).data()!.ledgerNetPaise ?? 0;

  before(async () => {
    await db.doc('settings/system').set({ inventoryEnabled: true }, { merge: true });
    await db.doc('products/nail').set({ code: 'SA0101', name: 'Nail', unit: 'Kg', sellingRatePaise: 250, wholesaleRatePaise: 200, active: true, stockQty: 100 });
    await db.doc('products/rope').set({ code: 'SA0102', name: 'Rope', unit: 'Piece', sellingRatePaise: 1000, wholesaleRatePaise: 900, active: true });
    await db.doc('customers/c3').set({ code: 'SHP-0003', shopName: 'Rope House', place: 'Kochi', active: true, priceLevel: 'wholesale' });
    [A, S] = await Promise.all([signedInCaller('admin@test.local'), signedInCaller('ravi@test.local')]);
  });

  it('an invoice takes tracked stock out and records it', async () => {
    const r = await S<{ id: string }>('createInvoice', {
      customerId: 'c3', items: [{ productId: 'nail', qty: 10.5 }, { productId: 'rope', qty: 2 }],
    });
    invoiceId = r.id;
    assert.equal(await stock('nail'), 89.5);
    assert.equal(await stock('rope'), undefined); // not tracked
    const inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.deepEqual(inv.stockOut, { nail: 10.5 });
    const moves = await db.collection('stock_moves').where('refId', '==', invoiceId).get();
    assert.equal(moves.size, 1);
    assert.equal(moves.docs[0].data().type, 'sale');
    assert.equal(moves.docs[0].data().qty, -10.5);
    assert.equal(moves.docs[0].data().balanceAfter, 89.5);
  });

  it('editing the invoice moves only the difference', async () => {
    await S('updateInvoice', { id: invoiceId, items: [{ productId: 'nail', qty: 12 }, { productId: 'rope', qty: 2 }] });
    assert.equal(await stock('nail'), 88);
    assert.deepEqual((await db.doc(`invoices/${invoiceId}`).get()).data()!.stockOut, { nail: 12 });
  });

  it('a return credits the shop, puts stock back and locks the invoice', async () => {
    const before = await bal();
    await rejects(S('createCreditNote', { invoiceId, returns: [{ line: 0, qty: 1 }], reason: 'Damaged' }), 'permission-denied');
    await rejects(A('createCreditNote', { invoiceId, returns: [{ line: 0, qty: 13 }], reason: 'Damaged' }), 'invalid-argument', 'still be returned');
    await rejects(A('createCreditNote', { invoiceId, returns: [{ line: 0, qty: 1 }], reason: '' }), 'invalid-argument', 'reason');
    const r = await A<{ id: string; number: string }>('createCreditNote', { invoiceId, returns: [{ line: 0, qty: 2 }], reason: 'Damaged' });
    creditId = r.id;
    assert.equal(r.number, `CN/${FY}/0001`);
    const cn = (await db.doc(`credit_notes/${creditId}`).get()).data()!;
    assert.equal(cn.totalPaise, 400); // 2 kg × ₹2.00 wholesale
    assert.equal(cn.salesmanId, 'ravi');
    assert.equal(await bal(), before - 400);
    assert.equal(await stock('nail'), 90);
    const inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.creditedPaise, 400);
    assert.deepEqual(inv.returnedQty, { 0: 2 });
    assert.equal(inv.balanceDuePaise, inv.grandTotalPaise - 400);
    assert.equal(inv.paymentStatus, 'partial');
    await rejects(A('createCreditNote', { invoiceId, returns: [{ line: 0, qty: 10.001 }], reason: 'x' }), 'invalid-argument', 'still be returned');
    await rejects(S('updateInvoice', { id: invoiceId, items: [{ productId: 'nail', qty: 1 }] }), 'failed-precondition', 'returns');
    await rejects(A('cancelInvoice', { id: invoiceId, reason: 'x' }), 'failed-precondition', 'credit notes');
  });

  it('cancelling the credit note and the invoice restores everything', async () => {
    const before = await bal();
    await rejects(S('cancelCreditNote', { id: creditId, reason: 'x' }), 'permission-denied');
    await A('cancelCreditNote', { id: creditId, reason: 'Entered twice' });
    assert.equal(await bal(), before + 400);
    assert.equal(await stock('nail'), 88);
    let inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.equal(inv.creditedPaise, 0);
    assert.deepEqual(inv.returnedQty, {});
    await rejects(A('cancelCreditNote', { id: creditId, reason: 'x' }), 'failed-precondition');
    await A('cancelInvoice', { id: invoiceId, reason: 'Test' });
    assert.equal(await stock('nail'), 100);
    inv = (await db.doc(`invoices/${invoiceId}`).get()).data()!;
    assert.deepEqual(inv.stockOut, {});
    const types = (await db.collection('stock_moves').where('productId', '==', 'nail').get()).docs.map((d) => d.data().type).sort();
    assert.deepEqual(types, ['returnCancel', 'returnIn', 'sale', 'saleCancel', 'saleEdit']);
  });
});
