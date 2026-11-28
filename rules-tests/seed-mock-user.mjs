import { randomUUID } from 'node:crypto';
import { deleteApp, initializeApp } from 'firebase/app';
import {
  connectAuthEmulator,
  createUserWithEmailAndPassword,
  getAuth,
  signInWithEmailAndPassword,
  signOut,
} from 'firebase/auth';
import {
  connectFirestoreEmulator,
  doc,
  getDoc,
  getFirestore,
  runTransaction,
  serverTimestamp,
  Timestamp,
} from 'firebase/firestore';

export const MOCK_EMAIL = 'demo@trackx.test';
export const MOCK_PASSWORD = 'TrackX@1234';

const PROJECT_ID = 'demo-trackx';
const AUTH_HOST = 'http://127.0.0.1:9099';
const FIRESTORE_HOST = '127.0.0.1';
const FIRESTORE_PORT = 8180;

async function commitTransaction(db, uid, { kind, wallet, amountPaise, note, occurredAt }) {
  const operationId = randomUUID().replaceAll('-', '');
  const walletRef = doc(db, 'users', uid, 'wallets', 'current');
  const entryRef = doc(db, 'users', uid, 'transactions', operationId);
  const receiptRef = doc(db, 'users', uid, 'operations', operationId);

  await runTransaction(db, async (tx) => {
    const walletSnap = await tx.get(walletRef);
    const current = walletSnap.data();
    const cash = current.cashPaise;
    const digital = current.digitalPaise;
    const delta = kind === 'credit' ? amountPaise : -amountPaise;
    const nextCash = wallet === 'cash' ? cash + delta : cash;
    const nextDigital = wallet === 'digital' ? digital + delta : digital;
    const nextRevision = current.revision + 1;
    const occurred = Timestamp.fromDate(occurredAt);

    tx.update(walletRef, {
      cashPaise: nextCash,
      digitalPaise: nextDigital,
      revision: nextRevision,
      lastOperationId: operationId,
      updatedAt: serverTimestamp(),
    });
    tx.set(entryRef, {
      kind,
      wallet,
      amountPaise,
      adjustmentDirection: 0,
      note,
      occurredAt: occurred,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      revision: 0,
      schemaVersion: 1,
      lastOperationId: operationId,
    });
    tx.set(receiptRef, {
      entryId: operationId,
      action: 'create',
      kind,
      wallet,
      amountPaise,
      note,
      occurredAt: occurred,
      expectedRevision: -1,
      resultRevision: 0,
      createdAt: serverTimestamp(),
    });
  });
}

async function main() {
  const app = initializeApp({
    apiKey: 'demo-trackx-local-only',
    appId: '1:000000000000:web:demo',
    projectId: PROJECT_ID,
  });
  const auth = getAuth(app);
  const db = getFirestore(app);
  connectAuthEmulator(auth, AUTH_HOST, { disableWarnings: true });
  connectFirestoreEmulator(db, FIRESTORE_HOST, FIRESTORE_PORT);

  try {
    let credential;
    try {
      credential = await createUserWithEmailAndPassword(
        auth,
        MOCK_EMAIL,
        MOCK_PASSWORD,
      );
    } catch (error) {
      if (error?.code !== 'auth/email-already-in-use') throw error;
      credential = await signInWithEmailAndPassword(
        auth,
        MOCK_EMAIL,
        MOCK_PASSWORD,
      );
    }

    const uid = credential.user.uid;
    const profileRef = doc(db, 'users', uid);
    const walletRef = doc(db, 'users', uid, 'wallets', 'current');
    const profileSnap = await getDoc(profileRef);

    if (!profileSnap.exists()) {
      await runTransaction(db, async (tx) => {
        tx.set(profileRef, {
          username: 'demo',
          nickname: 'Demo',
          currency: 'INR',
          schemaVersion: 1,
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        });
        tx.set(walletRef, {
          cashPaise: 0,
          digitalPaise: 0,
          revision: 0,
          lastOperationId: '',
          updatedAt: serverTimestamp(),
          schemaVersion: 1,
        });
      });

      const now = Date.now();
      await commitTransaction(db, uid, {
        kind: 'credit',
        wallet: 'cash',
        amountPaise: 250000,
        note: 'Opening cash',
        occurredAt: new Date(now - 2 * 3600 * 1000),
      });
      await commitTransaction(db, uid, {
        kind: 'credit',
        wallet: 'digital',
        amountPaise: 500000,
        note: 'Salary transfer',
        occurredAt: new Date(now - 3600 * 1000),
      });
      await commitTransaction(db, uid, {
        kind: 'debit',
        wallet: 'digital',
        amountPaise: 42050,
        note: 'Groceries',
        occurredAt: new Date(now - 15 * 60 * 1000),
      });
      console.log(`Seeded mock TrackX account (${uid}): ${MOCK_EMAIL}`);
    } else {
      console.log(`Mock TrackX account already exists (${uid}): ${MOCK_EMAIL}`);
    }

    await signOut(auth);
  } finally {
    await deleteApp(app);
  }
}

await main();
