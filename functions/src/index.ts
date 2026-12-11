import { setGlobalOptions } from 'firebase-functions/v2';
import { onCall } from 'firebase-functions/v2/https';

// Same region as Firestore (Mumbai). maxInstances caps cost if anything misbehaves.
setGlobalOptions({ region: 'asia-south1', maxInstances: 10, memory: '256MiB' });

/** Lets the app check that the functions are deployed before switching to server billing. */
export const ping = onCall(() => ({ ok: true, at: Date.now() }));

export { saveOrder, setOrderStatus } from './orders';
export { cancelInvoice, createInvoice, updateInvoice } from './invoices';
export { recordPayment, voidPayment } from './payments';
export { cancelCreditNote, createCreditNote } from './credits';
