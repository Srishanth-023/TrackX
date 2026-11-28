import { after, before, test } from 'node:test';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, doc, documentId, getDocFromServer, getDocsFromServer, increment,
  limit, orderBy, query, startAfter,
  runTransaction, serverTimestamp, setDoc, updateDoc, writeBatch,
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

test('only the owner can update the two profile names with a server timestamp', async () => {
  const uid = 'profile-editor';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const profile = doc(firestore, 'users', uid);
  const original = (await getDocFromServer(profile)).data();
  const names = { username: 'renamed', nickname: 'Renamed', updatedAt: serverTimestamp() };
  const other = environment.authenticatedContext('other-user').firestore();
  await assertFails(updateDoc(doc(other, 'users', uid), names));
  await assertFails(updateDoc(profile, { ...names, email: 'new@example.test' }));
  await assertFails(updateDoc(profile, { ...names, currency: 'USD' }));
  await assertFails(updateDoc(profile, { ...names, createdAt: serverTimestamp() }));
  await assertFails(updateDoc(profile, { ...names, nickname: 'n'.repeat(41) }));
  await assertFails(updateDoc(profile, { ...names, updatedAt: original.updatedAt }));
  await assertSucceeds(updateDoc(profile, names));
  const saved = (await getDocFromServer(profile)).data();
  if (saved.username !== names.username || saved.nickname !== names.nickname ||
      saved.currency !== original.currency || !saved.createdAt.isEqual(original.createdAt)) {
    throw new Error('Profile update changed the wrong fields.');
  }
});

test('an authenticated owner cannot write a malformed ledger bundle', async () => {
  const firestore = environment.authenticatedContext('owner').firestore();
  const batch = writeBatch(firestore);
  batch.update(doc(firestore, 'users/owner/wallets/current'), { cashPaise: 200 });
  batch.set(doc(firestore, 'users/owner/transactions/entry'), { amountPaise: 100 });
  batch.set(doc(firestore, 'users/owner/operations/operation'), { entryId: 'entry' });
  await assertFails(batch.commit());
});

function ledgerDocuments(firestore, uid, index, {
  kind = 'credit', name = 'cash', amount = 100, target = amount, direction = 0,
  note = '', revision = 1, cash = 100, digital = 0,
} = {}) {
  const id = index.toString(16).padStart(32, '0');
  const timestamp = new Date('2024-02-29T00:00:00Z');
  const path = `users/${uid}`;
  return {
    id,
    wallet: doc(firestore, `${path}/wallets/current`),
    entry: doc(firestore, `${path}/transactions/${id}`),
    operation: doc(firestore, `${path}/operations/${id}`),
    walletValues: {
      cashPaise: cash, digitalPaise: digital, revision, lastOperationId: id, updatedAt: serverTimestamp(),
    },
    entryValues: {
      kind, wallet: name, amountPaise: amount, adjustmentDirection: direction, note,
      occurredAt: timestamp, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      revision: 0, schemaVersion: 1, lastOperationId: id,
    },
    receiptValues: {
      action: kind === 'adjustment' ? 'adjust' : 'create', entryId: id,
      kind, wallet: name, amountPaise: target, note, occurredAt: timestamp,
      expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
    },
  };
}

function writeLedger(write, operation) {
  write.update(operation.wallet, operation.walletValues);
  write.set(operation.entry, operation.entryValues);
  write.set(operation.operation, operation.receiptValues);
  return write;
}

test('credit, debit and direct adjustments require the exact wallet delta', async () => {
  const uid = 'ledger-user';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = ledgerDocuments(firestore, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(firestore), credit).commit());
  await assertFails(writeLedger(writeBatch(firestore), credit).commit());
  const debit = ledgerDocuments(firestore, uid, 2, { kind: 'debit', amount: 50, revision: 2, cash: 50 });
  await assertSucceeds(writeLedger(writeBatch(firestore), debit).commit());
  const adjust = ledgerDocuments(firestore, uid, 3, {
    kind: 'adjustment', amount: 50, target: 0, direction: -1, revision: 3, cash: 0,
  });
  await assertSucceeds(writeLedger(writeBatch(firestore), adjust).commit());
  const wallet = (await getDocFromServer(credit.wallet)).data();
  if (wallet.cashPaise !== 0 || wallet.revision !== 3) throw new Error('Incorrect wallet state.');
});

test('rules reject uncoupled writes, forged deltas, oversized notes, and shared receipts', async () => {
  const uid = 'attested-ledger-user';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const valid = ledgerDocuments(firestore, uid, 1);
  await assertFails(updateDoc(valid.wallet, valid.walletValues));
  await assertFails(setDoc(valid.entry, valid.entryValues));
  await assertFails(setDoc(valid.operation, valid.receiptValues));
  await assertFails(writeLedger(writeBatch(firestore), ledgerDocuments(firestore, uid, 2, { cash: 0, digital: 100 })).commit());
  await assertFails(writeLedger(writeBatch(firestore), ledgerDocuments(firestore, uid, 3, { note: 'x'.repeat(201) })).commit());
  await assertFails(writeLedger(writeBatch(firestore), ledgerDocuments(firestore, uid, 4, { kind: 'debit', cash: -100 })).commit());
  const forged = { ...valid, receiptValues: { ...valid.receiptValues, amountPaise: 90 } };
  await assertFails(writeLedger(writeBatch(firestore), forged).commit());
  const extraEntry = ledgerDocuments(firestore, uid, 5).entry;
  const shared = writeLedger(writeBatch(firestore), valid).set(extraEntry, valid.entryValues);
  await assertFails(shared.commit());
  const wallet = (await getDocFromServer(valid.wallet)).data();
  if (wallet.cashPaise !== 0 || wallet.revision !== 0) throw new Error('Rejected write mutated the wallet.');
});

test('competing transactions preserve both credits and serialize wallet revisions', async () => {
  const uid = 'concurrent-ledger-user';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = (session, index) => runTransaction(session, async (transaction) => {
    const operation = ledgerDocuments(session, uid, index);
    await transaction.get(operation.wallet);
    delete operation.walletValues.digitalPaise;
    operation.walletValues.cashPaise = increment(100);
    operation.walletValues.revision = increment(1);
    writeLedger(transaction, operation);
  });
  const secondSession = environment.authenticatedContext(uid).firestore();
  await Promise.all([credit(firestore, 1), credit(secondSession, 2)]);
  const wallet = (await getDocFromServer(ledgerDocuments(firestore, uid, 1).wallet)).data();
  if (wallet.cashPaise !== 200 || wallet.revision !== 2) throw new Error('Lost a concurrent credit.');
});

test('operation receipts are immutable and private to their account', async () => {
  const uid = 'receipt-owner';
  const owner = environment.authenticatedContext(uid).firestore();
  const other = environment.authenticatedContext('receipt-other').firestore();
  await assertSucceeds(bootstrap(owner, uid));
  const saved = ledgerDocuments(owner, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(owner), saved).commit());
  await assertFails(updateDoc(saved.operation, { note: 'changed' }));
  await assertFails(deleteDoc(saved.operation));
  const foreign = ledgerDocuments(other, uid, 1);
  await assertFails(getDocFromServer(foreign.operation));
  await assertFails(getDocFromServer(foreign.entry));
  await assertFails(updateDoc(foreign.entry, { note: 'changed' }));
  const receipt = await assertSucceeds(getDocFromServer(saved.operation));
  if (receipt.get('note') !== '' || receipt.get('amountPaise') !== 100) {
    throw new Error('Rejected changes modified the receipt.');
  }
});

test('only the matching owner can query a bounded ledger page', async () => {
  const path = 'users/ledger-user/transactions';
  const firestore = environment.authenticatedContext('ledger-user').firestore();
  const other = environment.authenticatedContext('other-owner').firestore();
  const ledger = collection(firestore, path);
  await assertSucceeds(getDocsFromServer(query(ledger, orderBy('occurredAt', 'desc'), limit(100))));
  await assertFails(getDocsFromServer(ledger));
  await assertFails(getDocsFromServer(query(ledger, limit(101))));
  await assertFails(getDocsFromServer(query(collection(other, path), limit(100))));
});

test('cursor keeps equal occurrence timestamps in deterministic document order', async () => {
  const firestore = environment.authenticatedContext('ledger-user').firestore();
  const ledger = collection(firestore, 'users/ledger-user/transactions');
  const ordered = [orderBy('occurredAt', 'desc'), orderBy(documentId(), 'desc')];
  const first = (await getDocsFromServer(query(ledger, ...ordered, limit(1)))).docs[0];
  const second = (await getDocsFromServer(query(ledger, ...ordered,
    startAfter(first.get('occurredAt'), first.id), limit(1)))).docs[0];
  if (!first || !second || first.id <= second.id ||
      !first.get('occurredAt').isEqual(second.get('occurredAt'))) {
    throw new Error('Equal occurrence times were not ordered by document ID.');
  }
});

test('edits preserve timestamps, reverse old contributions, and reject stale versions', async () => {
  const uid = 'editing-user';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const original = ledgerDocuments(firestore, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(firestore), original).commit());
  const createdAt = (await getDocFromServer(original.entry)).get('createdAt');

  function edit(index, { expected = 0, revision = 2, cash = 0, digital = 150, note = '' } = {}) {
    const update = ledgerDocuments(firestore, uid, index, { name: 'digital', amount: 150, revision, cash, digital, note });
    update.entry = original.entry;
    Object.assign(update.receiptValues, { action: 'edit', entryId: original.id, expectedRevision: expected, resultRevision: expected + 1 });
    Object.assign(update.entryValues, { revision: expected + 1, createdAt });
    return update;
  }

  await assertFails(writeLedger(writeBatch(firestore), edit(2, { cash: 100, digital: 150 })).commit());
  const forgedTime = edit(3);
  forgedTime.entryValues.createdAt = serverTimestamp();
  await assertFails(writeLedger(writeBatch(firestore), forgedTime).commit());
  const future = edit(7);
  const tomorrow = new Date(Date.now() + 86400000);
  future.entryValues.occurredAt = tomorrow;
  future.receiptValues.occurredAt = tomorrow;
  await assertFails(writeLedger(writeBatch(firestore), future).commit());
  await assertSucceeds(writeLedger(writeBatch(firestore), edit(4)).commit());
  await assertFails(writeLedger(writeBatch(firestore), edit(5, { revision: 3 })).commit());
  await assertSucceeds(writeLedger(writeBatch(firestore), edit(6, { expected: 1, revision: 3, note: 'Updated' })).commit());
  await assertFails(deleteDoc(original.entry));
  const wallet = (await getDocFromServer(original.wallet)).data();
  const entry = (await getDocFromServer(original.entry)).data();
  if (wallet.cashPaise !== 0 || wallet.digitalPaise !== 150 ||
      entry.note !== 'Updated' || entry.revision !== 2 || !entry.createdAt.isEqual(createdAt)) {
    throw new Error('Edit breached the wallet or entry invariant.');
  }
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
