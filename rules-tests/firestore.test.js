import { after, before, test } from 'node:test';

import { assertFails, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, doc, getDocFromServer, getDocsFromServer,
  setDoc, updateDoc, writeBatch,
} from 'firebase/firestore';

let environment;

before(async () => {
  if (process.env.FIRESTORE_EMULATOR_HOST !== '127.0.0.1:8180') {
    throw new Error('Run this suite against the configured local Firestore emulator.');
  }

  environment = await initializeTestEnvironment({ projectId: 'demo-trackx' });
  await environment.withSecurityRulesDisabled(async (admin) => {
    const firestore = admin.firestore();
    await setDoc(doc(firestore, 'users/owner'), { nickname: 'Fixture' });
    await setDoc(doc(firestore, 'users/owner/wallets/current'), { cashPaise: 100 });
  });
});

after(async () => {
  await environment?.cleanup();
});

for (const identity of ['unauthenticated', 'another-user', 'owner']) {
  test(`${identity} cannot read a profile, list a collection, or mutate a wallet`, async () => {
    const firestore = (identity === 'unauthenticated'
      ? environment.unauthenticatedContext()
      : environment.authenticatedContext(identity)).firestore();
    const profile = doc(firestore, 'users/owner');
    const wallet = doc(firestore, 'users/owner/wallets/current');

    await assertFails(getDocFromServer(profile));
    await assertFails(getDocsFromServer(collection(firestore, 'users/owner/wallets')));
    await assertFails(updateDoc(wallet, { cashPaise: 200 }));
    await assertFails(deleteDoc(wallet));
  });
}

test('an authenticated user cannot create documents on unknown paths', async () => {
  const firestore = environment.authenticatedContext('owner').firestore();
  await assertFails(setDoc(doc(firestore, 'unknown/document'), { value: 1 }));
});

test('an authenticated owner cannot write a ledger bundle during Phase 01', async () => {
  const firestore = environment.authenticatedContext('owner').firestore();
  const batch = writeBatch(firestore);
  batch.update(doc(firestore, 'users/owner/wallets/current'), { cashPaise: 200 });
  batch.set(doc(firestore, 'users/owner/transactions/entry'), { amountPaise: 100 });
  batch.set(doc(firestore, 'users/owner/operations/operation'), { entryId: 'entry' });
  await assertFails(batch.commit());
});
