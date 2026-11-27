import { after, before, test } from 'node:test';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, doc, getDocFromServer, getDocsFromServer,
  serverTimestamp, setDoc, updateDoc, writeBatch,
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

for (const identity of ['unauthenticated', 'another-user']) {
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

test('an authenticated owner cannot write a ledger bundle during Phase 02', async () => {
  const firestore = environment.authenticatedContext('owner').firestore();
  const batch = writeBatch(firestore);
  batch.update(doc(firestore, 'users/owner/wallets/current'), { cashPaise: 200 });
  batch.set(doc(firestore, 'users/owner/transactions/entry'), { amountPaise: 100 });
  batch.set(doc(firestore, 'users/owner/operations/operation'), { entryId: 'entry' });
  await assertFails(batch.commit());
});

function profileData(overrides = {}) {
  return {
    username: 'owner', nickname: 'Sam', currency: 'INR', schemaVersion: 1,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(), ...overrides,
  };
}

function walletData(overrides = {}) {
  return {
    cashPaise: 0, digitalPaise: 0, revision: 0, lastOperationId: '',
    schemaVersion: 1, updatedAt: serverTimestamp(), ...overrides,
  };
}

function bootstrap(firestore, uid, profile = profileData(), wallet = walletData()) {
  const batch = writeBatch(firestore);
  batch.set(doc(firestore, `users/${uid}`), profile);
  batch.set(doc(firestore, `users/${uid}/wallets/current`), wallet);
  return batch.commit();
}

test('owner can create both documents atomically and read them individually', async () => {
  const firestore = environment.authenticatedContext('first-user').firestore();
  const profile = doc(firestore, 'users/first-user');
  const wallet = doc(firestore, 'users/first-user/wallets/current');
  await assertSucceeds(bootstrap(firestore, 'first-user'));
  await assertSucceeds(getDocFromServer(profile));
  await assertSucceeds(getDocFromServer(wallet));
  await assertFails(getDocsFromServer(collection(firestore, 'users/first-user/wallets')));
  await assertFails(bootstrap(firestore, 'first-user'));
  await assertFails(updateDoc(wallet, { cashPaise: 1 }));
  await assertFails(deleteDoc(profile));
});

test('bootstrap rejects partial writes, a different UID, and malformed data', async () => {
  const firestore = environment.authenticatedContext('second-user').firestore();
  const profile = doc(firestore, 'users/second-user');
  const wallet = doc(firestore, 'users/second-user/wallets/current');
  await assertFails(setDoc(profile, profileData()));
  await assertFails(setDoc(wallet, walletData()));
  await assertFails(bootstrap(firestore, 'unowned-user'));
  await assertFails(bootstrap(firestore, 'second-user', profileData({ currency: 'USD' })));
  await assertFails(bootstrap(firestore, 'second-user', profileData({ username: ' padded ' })));
  await assertFails(bootstrap(firestore, 'second-user', profileData({ extra: true })));
  await assertFails(bootstrap(firestore, 'second-user', profileData(), walletData({ cashPaise: 1 })));
  await assertFails(bootstrap(firestore, 'second-user', profileData({ createdAt: new Date(0) })));
});
