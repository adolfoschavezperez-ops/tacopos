const fs = require('fs');
const { strict: assert } = require('assert');
require('./safeTestEnvironment');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { collection, doc, getDoc, getDocs, increment, query, runTransaction, setDoc, updateDoc, where } = require('firebase/firestore');

const R = 'tacopos';
const B = 'aviacion';
let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-distributed-order-capture',
    firestore: { rules: fs.readFileSync('firestore.rules', 'utf8') },
  });
});
after(async () => env?.cleanup());

const db = (uid = 'waiter') => env.authenticatedContext(uid).firestore();
const ref = (database, path) => doc(database, `restaurants/${R}/${path}`);

async function seedOrder(pendingCaptureCount = 0) {
  await env.withSecurityRulesDisabled((context) => setDoc(
    ref(context.firestore(), 'orders/order-1'),
    {
      restaurantId: R, branchId: B, status: 'open', paymentStatus: 'pending',
      total: 20, pendingTotal: 20, pendingCaptureCount,
      captureCoordinatorRevision: 0,
    },
  ));
}

describe('distributed capture coordination rules', () => {
  beforeEach(async () => env.clearFirestore());

  it('clients cannot forge the server-owned pending count or jump the shared revision', async () => {
    await seedOrder(1);
    const order = ref(db(), 'orders/order-1');
    await assertFails(updateDoc(order, { pendingCaptureCount: 0 }));
    await assertFails(updateDoc(order, { captureCoordinatorRevision: 5 }));
    await assertSucceeds(updateDoc(order, { captureCoordinatorRevision: 1 }));
    await assertFails(setDoc(ref(db(), 'orders/fake-pending'), {
      restaurantId: R, branchId: B, status: 'open', pendingCaptureCount: 1,
    }));
  });

  it('blocks item writes, payments, and terminal transitions while a capture is pending', async () => {
    await seedOrder(1);
    const database = db();
    await assertFails(setDoc(ref(database, 'orders/order-1/items/item-1'), {
      restaurantId: R, branchId: B, qty: 1, status: 'active',
    }));
    await assertFails(setDoc(ref(database, 'orders/order-1/payments/payment-1'), {
      restaurantId: R, branchId: B, status: 'active', amount: 20,
    }));
    await assertFails(runTransaction(database, async (transaction) => {
      const orderDoc = await transaction.get(ref(database, 'orders/order-1'));
      transaction.set(ref(database, 'orders/order-1/payments/payment-transaction'), {
        restaurantId: R, branchId: B, status: 'active', amount: 20,
      });
      transaction.update(orderDoc.ref, { captureCoordinatorRevision: 1 });
    }));
    // A +32 checkout advances captureRevision only. The shared pending count
    // must still fence it while a +33 distributed capture is unresolved.
    await assertFails(runTransaction(database, async (transaction) => {
      const orderDoc = await transaction.get(ref(database, 'orders/order-1'));
      transaction.set(ref(database, 'orders/order-1/payments/legacy-payment'), {
        restaurantId: R, branchId: B, orderId: 'order-1',
        status: 'active', method: 'cash', baseAmount: 20,
      });
      transaction.update(orderDoc.ref, { captureRevision: increment(1) });
    }));
    await assertFails(updateDoc(ref(database, 'orders/order-1'), {
      status: 'paid', paymentStatus: 'paid', pendingCaptureCount: 1,
    }));
  });

  it('allows ordinary item and payment writes when no capture is pending', async () => {
    await seedOrder(0);
    const database = db();
    await assertSucceeds(setDoc(ref(database, 'orders/order-1/items/item-1'), {
      restaurantId: R, branchId: B, qty: 1, status: 'active',
    }));
    await assertSucceeds(runTransaction(database, async (transaction) => {
      const orderDoc = await transaction.get(ref(database, 'orders/order-1'));
      transaction.set(ref(database, 'orders/order-1/payments/payment-1'), {
        restaurantId: R, branchId: B, status: 'active', amount: 20,
      });
      transaction.update(orderDoc.ref, { captureCoordinatorRevision: 1 });
    }));
  });

  it('lets an operational device read same-branch session metadata but never write it', async () => {
    await env.withSecurityRulesDisabled(async (context) => {
      const adminDb = context.firestore();
      await setDoc(ref(adminDb, 'devices/waiter'), {
        restaurantId: R, branchId: B, active: true,
      });
      await setDoc(ref(adminDb, 'orders/order-1/captureSessions/session-1'), {
        restaurantId: R, branchId: B, orderId: 'order-1', state: 'pending',
      });
    });
    const session = ref(db(), 'orders/order-1/captureSessions/session-1');
    assert.equal((await assertSucceeds(getDoc(session))).data().state, 'pending');
    await assertSucceeds(getDocs(query(
      collection(db(), 'restaurants/tacopos/orders/order-1/captureSessions'),
      where('branchId', '==', B),
      where('state', '==', 'pending'),
    )));
    await assertFails(getDocs(query(
      collection(db(), 'restaurants/tacopos/orders/order-1/captureSessions'),
      where('state', '==', 'pending'),
    )));
    await assertFails(updateDoc(session, { state: 'resolved' }));
    await assertFails(setDoc(ref(db(), 'orders/order-1/captureSessions/fake'), {
      restaurantId: R, branchId: B, orderId: 'order-1', state: 'pending',
    }));
  });
});
