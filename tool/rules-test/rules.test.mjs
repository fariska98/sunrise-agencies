// Firestore security rules tests. Run from the project root:
//   firebase emulators:exec --only firestore "node --test tool/rules-test/rules.test.mjs"
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  deleteDoc, doc, getDoc, getDocs, collection, query, serverTimestamp, setDoc, updateDoc, where, writeBatch,
} from 'firebase/firestore';

let env;
const ADMIN = 'admin1', SALES = 'sales1', OFF = 'sales2', STRANGER = 'nobody';

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-sunrise',
    firestore: { rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(() => env.cleanup());

async function seed({ bootstrap = true, serverBilling = false } = {}) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'users', ADMIN), { name: 'Admin', role: 'admin', active: true });
    await setDoc(doc(db, 'users', SALES), { name: 'Ravi', role: 'salesman', active: true });
    await setDoc(doc(db, 'users', OFF), { name: 'Former', role: 'salesman', active: false });
    await setDoc(doc(db, 'products', 'p1'), { name: 'Nail', code: 'N-1', sellingRatePaise: 1000, wholesaleRatePaise: 900, active: true });
    await setDoc(doc(db, 'product_costs', 'p1'), { purchaseRatePaise: 700 });
    await setDoc(doc(db, 'customers', 'c1'), { shopName: 'Shop', code: 'SHP-0001' });
    await setDoc(doc(db, 'usernames', 'ravi'), { uid: SALES, email: 'ravi@example.com' });
    if (bootstrap) await setDoc(doc(db, 'settings', 'bootstrap'), { done: true, adminUid: ADMIN });
    if (serverBilling) await setDoc(doc(db, 'settings', 'system'), { serverBilling: true });
  });
}

const as = (uid) => (uid ? env.authenticatedContext(uid) : env.unauthenticatedContext()).firestore();
const auditEntry = (uid) => ({ action: 'x', userId: uid, at: serverTimestamp() });

beforeEach(async () => { await env.clearFirestore(); });

describe('first-admin bootstrap', () => {
  test('first user can become admin only together with the bootstrap doc', async () => {
    await env.clearFirestore();
    const db = as('first');
    await assertFails(setDoc(doc(db, 'users', 'first'), { role: 'admin', active: true }));
    const b = writeBatch(db);
    b.set(doc(db, 'users', 'first'), { role: 'admin', active: true });
    b.set(doc(db, 'settings', 'bootstrap'), { done: true, adminUid: 'first' });
    await assertSucceeds(b.commit());
  });

  test('nobody can bootstrap once it is done', async () => {
    await seed();
    const db = as('intruder');
    const b = writeBatch(db);
    b.set(doc(db, 'users', 'intruder'), { role: 'admin', active: true });
    b.set(doc(db, 'settings', 'bootstrap'), { done: true, adminUid: 'intruder' });
    await assertFails(b.commit());
    await assertFails(setDoc(doc(db, 'users', 'intruder'), { role: 'salesman', active: true }));
  });

  test('anyone can check whether setup is needed', async () => {
    await seed();
    await assertSucceeds(getDoc(doc(as(null), 'settings', 'bootstrap')));
  });
});

describe('users', () => {
  test('salesman reads only own profile; cannot list staff', async () => {
    await seed();
    await assertSucceeds(getDoc(doc(as(SALES), 'users', SALES)));
    await assertFails(getDoc(doc(as(SALES), 'users', ADMIN)));
    await assertFails(getDocs(collection(as(SALES), 'users')));
    await assertSucceeds(getDocs(collection(as(ADMIN), 'users')));
  });

  test('salesman cannot promote or reactivate themself', async () => {
    await seed();
    await assertFails(updateDoc(doc(as(SALES), 'users', SALES), { role: 'admin' }));
    await assertFails(updateDoc(doc(as(OFF), 'users', OFF), { active: true }));
    await assertSucceeds(updateDoc(doc(as(SALES), 'users', SALES), { name: 'Ravi K', phone: '9847012345' }));
  });

  test('admin creates and deactivates salesmen but cannot deactivate themself', async () => {
    await seed();
    await assertSucceeds(setDoc(doc(as(ADMIN), 'users', 'new'), { role: 'salesman', active: true }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'users', SALES), { active: false }));
    await assertFails(updateDoc(doc(as(ADMIN), 'users', ADMIN), { active: false }));
    await assertFails(setDoc(doc(as(ADMIN), 'users', 'x'), { role: 'superuser', active: true }));
  });

  test('usernames: single get is public, listing is not, duplicates rejected', async () => {
    await seed();
    await assertSucceeds(getDoc(doc(as(null), 'usernames', 'ravi')));
    await assertFails(getDocs(collection(as(null), 'usernames')));
    await assertFails(setDoc(doc(as(ADMIN), 'usernames', 'ravi'), { uid: 'other', email: 'o@x.com' }));
    await assertFails(setDoc(doc(as(SALES), 'usernames', 'new'), { uid: SALES, email: 'x@x.com' }));
  });
});

describe('products', () => {
  test('active staff read products; strangers and deactivated users cannot', async () => {
    await seed();
    await assertSucceeds(getDoc(doc(as(SALES), 'products', 'p1')));
    await assertFails(getDoc(doc(as(OFF), 'products', 'p1')));
    await assertFails(getDoc(doc(as(STRANGER), 'products', 'p1')));
    await assertFails(getDoc(doc(as(null), 'products', 'p1')));
  });

  test('only admin changes prices; nobody deletes', async () => {
    await seed();
    await assertFails(updateDoc(doc(as(SALES), 'products', 'p1'), { sellingRatePaise: 1 }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'products', 'p1'), { sellingRatePaise: 1100 }));
    await assertFails(updateDoc(doc(as(ADMIN), 'products', 'p1'), { sellingRatePaise: -5 }));
    await assertFails(updateDoc(doc(as(ADMIN), 'products', 'p1'), { sellingRatePaise: 10.5 }));
    await assertFails(deleteDoc(doc(as(ADMIN), 'products', 'p1')));
  });

  test('purchase rates are admin-only', async () => {
    await seed();
    await assertFails(getDoc(doc(as(SALES), 'product_costs', 'p1')));
    await assertFails(getDocs(collection(as(SALES), 'product_costs')));
    await assertSucceeds(getDoc(doc(as(ADMIN), 'product_costs', 'p1')));
  });

  test('categories: everyone reads, admin writes', async () => {
    await seed();
    await assertFails(setDoc(doc(as(SALES), 'categories', 'c'), { name: 'X' }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'categories', 'c'), { name: 'X' }));
    await assertSucceeds(getDocs(collection(as(SALES), 'categories')));
  });
});

describe('shops', () => {
  test('all active staff read all shops; only admin writes; code is immutable', async () => {
    await seed();
    await assertSucceeds(getDocs(collection(as(SALES), 'customers')));
    await assertFails(setDoc(doc(as(SALES), 'customers', 'c2'), { shopName: 'X', code: 'SHP-9' }));
    await assertFails(updateDoc(doc(as(SALES), 'customers', 'c1'), { shopName: 'Y' }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'customers', 'c1'), { shopName: 'Y' }));
    await assertFails(updateDoc(doc(as(ADMIN), 'customers', 'c1'), { code: 'SHP-0099' }));
  });
});

describe('audit log', () => {
  test('append-only, attributed to the writer, admin-readable', async () => {
    await seed();
    await assertSucceeds(setDoc(doc(as(SALES), 'audit_logs', 'a1'), auditEntry(SALES)));
    await assertFails(setDoc(doc(as(SALES), 'audit_logs', 'a2'), auditEntry(ADMIN)));
    await assertFails(setDoc(doc(as(SALES), 'audit_logs', 'a3'), { action: 'x', userId: SALES, at: new Date(2000, 1, 1) }));
    await assertFails(getDoc(doc(as(SALES), 'audit_logs', 'a1')));
    await assertSucceeds(getDoc(doc(as(ADMIN), 'audit_logs', 'a1')));
    await assertFails(updateDoc(doc(as(ADMIN), 'audit_logs', 'a1'), { action: 'edited' }));
    await assertFails(deleteDoc(doc(as(ADMIN), 'audit_logs', 'a1')));
  });
});

describe('shop balances and counters (server billing)', () => {
  test('ledger fields are server-only', async () => {
    await seed({ serverBilling: true });
    await assertFails(updateDoc(doc(as(ADMIN), 'customers', 'c1'), { ledgerNetPaise: 0 }));
    await assertFails(updateDoc(doc(as(ADMIN), 'customers', 'c1'), { lastInvoiceAt: new Date() }));
    await assertFails(setDoc(doc(as(ADMIN), 'customers', 'c3'), { shopName: 'Z', code: 'SHP-3', ledgerNetPaise: -500 }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'customers', 'c3'), { shopName: 'Z', code: 'SHP-3', openingBalancePaise: 500 }));
  });

  test('bill-number counters cannot be changed from the app', async () => {
    await seed({ serverBilling: true });
    await assertSucceeds(setDoc(doc(as(ADMIN), 'counters', 'customers'), { next: 2 }));
    await assertFails(setDoc(doc(as(ADMIN), 'counters', 'invoice-26-27'), { next: 1 }));
    await assertFails(getDoc(doc(as(SALES), 'counters', 'customers')));
  });
});

describe('billing documents (server billing)', () => {
  async function seedBilling(opts = { serverBilling: true }) {
    await seed(opts);
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'orders', 'o1'), { salesmanId: SALES, customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'orders', 'o2'), { salesmanId: 'other', customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'invoices', 'i1'), { salesmanId: SALES, customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'invoices', 'i2'), { salesmanId: 'other', customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'invoices', 'i1', 'revisions', '1'), { grandTotalPaise: 1 });
      await setDoc(doc(db, 'payments', 'r1'), { collectedById: SALES, invoiceSalesmanId: null, customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'payments', 'r2'), { collectedById: ADMIN, invoiceSalesmanId: SALES, customerId: 'c1', date: new Date() });
      await setDoc(doc(db, 'payments', 'r3'), { collectedById: ADMIN, invoiceSalesmanId: 'other', customerId: 'c1', date: new Date() });
    });
  }

  test('nobody writes orders, invoices or payments directly', async () => {
    await seedBilling();
    for (const uid of [ADMIN, SALES]) {
      await assertFails(setDoc(doc(as(uid), 'orders', 'new'), { salesmanId: uid }));
      await assertFails(updateDoc(doc(as(uid), 'invoices', 'i1'), { grandTotalPaise: 1 }));
      await assertFails(setDoc(doc(as(uid), 'payments', 'new'), { collectedById: uid, amountPaise: 1 }));
      await assertFails(deleteDoc(doc(as(uid), 'invoices', 'i1')));
    }
  });

  test('admin reads everything', async () => {
    await seedBilling();
    await assertSucceeds(getDocs(collection(as(ADMIN), 'orders')));
    await assertSucceeds(getDocs(collection(as(ADMIN), 'invoices')));
    await assertSucceeds(getDocs(collection(as(ADMIN), 'payments')));
    await assertSucceeds(getDoc(doc(as(ADMIN), 'invoices', 'i1', 'revisions', '1')));
  });

  test('salesman reads only own orders and invoices', async () => {
    await seedBilling();
    const db = as(SALES);
    await assertSucceeds(getDoc(doc(db, 'orders', 'o1')));
    await assertFails(getDoc(doc(db, 'orders', 'o2')));
    await assertFails(getDocs(collection(db, 'orders')));
    await assertSucceeds(getDocs(query(collection(db, 'orders'), where('salesmanId', '==', SALES))));
    await assertSucceeds(getDoc(doc(db, 'invoices', 'i1')));
    await assertFails(getDoc(doc(db, 'invoices', 'i2')));
    await assertSucceeds(getDocs(query(collection(db, 'invoices'), where('salesmanId', '==', SALES), where('customerId', '==', 'c1'))));
    await assertFails(getDoc(doc(db, 'invoices', 'i1', 'revisions', '1')));
    await assertFails(getDoc(doc(as(OFF), 'orders', 'o1')));
  });

  test('salesman reads payments they collected or for their invoices', async () => {
    await seedBilling();
    const db = as(SALES);
    await assertSucceeds(getDoc(doc(db, 'payments', 'r1')));
    await assertSucceeds(getDoc(doc(db, 'payments', 'r2')));
    await assertFails(getDoc(doc(db, 'payments', 'r3')));
    await assertSucceeds(getDocs(query(collection(db, 'payments'), where('collectedById', '==', SALES))));
    await assertFails(getDocs(query(collection(db, 'payments'), where('customerId', '==', 'c1'))));
  });
});

describe('billing in test mode (free plan, no Cloud Functions)', () => {
  test('staff write their own bills; ledger and counters move only by the rules', async () => {
    await seed();
    const s = as(SALES);
    await assertSucceeds(setDoc(doc(s, 'orders', 'o9'), { salesmanId: SALES, number: 'ORD/26-27/0001', fy: '26-27', status: 'pending' }));
    await assertFails(setDoc(doc(s, 'orders', 'o10'), { salesmanId: ADMIN, number: 'X', status: 'pending' }));
    await assertSucceeds(updateDoc(doc(s, 'orders', 'o9'), { status: 'completed' }));
    await assertFails(updateDoc(doc(s, 'orders', 'o9'), { number: 'ORD/26-27/0099' }));
    await assertSucceeds(setDoc(doc(s, 'invoices', 'i9'), { salesmanId: SALES, customerId: 'c1', number: 'INV/26-27/0001', fy: '26-27', grandTotalPaise: 1000, status: 'active' }));
    await assertFails(updateDoc(doc(s, 'invoices', 'i9'), { status: 'cancelled' }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'invoices', 'i9'), { status: 'cancelled' }));
    await assertSucceeds(setDoc(doc(s, 'payments', 'r9'), { collectedById: SALES, customerId: 'c1', amountPaise: 500 }));
    await assertFails(setDoc(doc(s, 'payments', 'r10'), { collectedById: ADMIN, customerId: 'c1', amountPaise: 500 }));
    await assertFails(updateDoc(doc(s, 'payments', 'r9'), { status: 'void' }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'payments', 'r9'), { status: 'void', voidReason: 'x' }));
    await assertFails(updateDoc(doc(as(ADMIN), 'payments', 'r9'), { amountPaise: 1 }));
    await assertFails(deleteDoc(doc(as(ADMIN), 'invoices', 'i9')));
    // Ledger: staff may move only the ledger fields; other shop fields stay admin-only.
    await assertSucceeds(updateDoc(doc(s, 'customers', 'c1'), { ledgerNetPaise: 500 }));
    await assertFails(updateDoc(doc(s, 'customers', 'c1'), { ledgerNetPaise: 0, shopName: 'Hacked' }));
    // Counters advance one step at a time.
    await assertSucceeds(setDoc(doc(s, 'counters', 'invoice-26-27'), { next: 2 }));
    await assertSucceeds(setDoc(doc(s, 'counters', 'invoice-26-27'), { next: 3 }));
    await assertFails(setDoc(doc(s, 'counters', 'invoice-26-27'), { next: 1 }));
    await assertFails(setDoc(doc(s, 'counters', 'customers'), { next: 9 }));
    // Deactivated staff can do nothing.
    await assertFails(setDoc(doc(as(OFF), 'orders', 'o11'), { salesmanId: OFF, status: 'pending' }));
  });

  test('switching to server billing closes app writes', async () => {
    await seed({ serverBilling: true });
    await assertFails(setDoc(doc(as(SALES), 'orders', 'o9'), { salesmanId: SALES, status: 'pending' }));
    await assertFails(setDoc(doc(as(ADMIN), 'invoices', 'i9'), { salesmanId: ADMIN, grandTotalPaise: 1 }));
    await assertFails(setDoc(doc(as(SALES), 'counters', 'invoice-26-27'), { next: 1 }));
  });

  test('only the admin changes the billing engine', async () => {
    await seed();
    await assertFails(setDoc(doc(as(SALES), 'settings', 'system'), { serverBilling: false }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'settings', 'system'), { serverBilling: true }));
  });
});

describe('inventory and returns (phase 4)', () => {
  test('salesman billing may move stock only, in test mode', async () => {
    await seed();
    const s = as(SALES);
    await assertSucceeds(updateDoc(doc(s, 'products', 'p1'), { stockQty: 7.5, stockUpdatedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(s, 'products', 'p1'), { stockQty: 7, sellingRatePaise: 1 }));
    await assertFails(updateDoc(doc(s, 'products', 'p1'), { stockQty: 'lots' }));
    await assertFails(updateDoc(doc(as(OFF), 'products', 'p1'), { stockQty: 1 }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'products', 'p1'), { stockQty: 50 }));
  });

  test('stock history: written as yourself, read by admin, never changed', async () => {
    await seed();
    const s = as(SALES);
    await assertSucceeds(setDoc(doc(s, 'stock_moves', 'm1'), { userId: SALES, qty: -2, productId: 'p1' }));
    await assertFails(setDoc(doc(s, 'stock_moves', 'm2'), { userId: ADMIN, qty: -2, productId: 'p1' }));
    await assertFails(getDoc(doc(s, 'stock_moves', 'm1')));
    await assertSucceeds(getDoc(doc(as(ADMIN), 'stock_moves', 'm1')));
    await assertFails(updateDoc(doc(as(ADMIN), 'stock_moves', 'm1'), { qty: 5 }));
    await assertFails(deleteDoc(doc(as(ADMIN), 'stock_moves', 'm1')));
  });

  test('turning on inventory (settings/system without serverBilling) keeps test-mode billing open', async () => {
    await seed();
    await env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'settings', 'system'), { inventoryEnabled: true }));
    await assertSucceeds(setDoc(doc(as(SALES), 'orders', 'o1'), { salesmanId: SALES, status: 'pending' }));
    await assertSucceeds(updateDoc(doc(as(SALES), 'products', 'p1'), { stockQty: 4 }));
  });

  test('server billing closes stock writes to salesmen; admin keeps stock entries', async () => {
    await seed({ serverBilling: true });
    await assertFails(updateDoc(doc(as(SALES), 'products', 'p1'), { stockQty: 1 }));
    await assertFails(setDoc(doc(as(SALES), 'stock_moves', 'm1'), { userId: SALES, qty: -1 }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'products', 'p1'), { stockQty: 10 }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'stock_moves', 'm1'), { userId: ADMIN, qty: 10 }));
  });

  test('credit notes: admin only; salesman reads those on own invoices', async () => {
    await seed();
    const cn = { salesmanId: SALES, customerId: 'c1', invoiceId: 'i1', totalPaise: 500, status: 'active' };
    await assertFails(setDoc(doc(as(SALES), 'credit_notes', 'cn1'), cn));
    await assertFails(setDoc(doc(as(ADMIN), 'credit_notes', 'cn0'), { ...cn, totalPaise: 0 }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'credit_notes', 'cn1'), cn));
    await assertSucceeds(getDoc(doc(as(SALES), 'credit_notes', 'cn1')));
    await assertFails(getDoc(doc(as(OFF), 'credit_notes', 'cn1')));
    await assertFails(updateDoc(doc(as(ADMIN), 'credit_notes', 'cn1'), { totalPaise: 1 }));
    await assertSucceeds(updateDoc(doc(as(ADMIN), 'credit_notes', 'cn1'), { status: 'cancelled', cancelReason: 'x' }));
    await assertSucceeds(setDoc(doc(as(ADMIN), 'counters', 'credit-26-27'), { next: 2 }));
    await assertFails(deleteDoc(doc(as(ADMIN), 'credit_notes', 'cn1')));
  });

  test('server billing: credit notes only through the server', async () => {
    await seed({ serverBilling: true });
    await assertFails(setDoc(doc(as(ADMIN), 'credit_notes', 'cn1'), { salesmanId: SALES, totalPaise: 500 }));
  });
});

test('unknown collections are denied', async () => {
  await seed();
  await assertFails(setDoc(doc(as(ADMIN), 'returns', 'x1'), { total: 1 }));
});
