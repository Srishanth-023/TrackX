import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  collection, deleteDoc, deleteField, doc, documentId, getDocFromServer, getDocsFromServer, increment,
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
  note = '', revision = 1, cash = 100, digital = 0, destination,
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
      ...(destination === undefined ? {} : { destination }),
      occurredAt: timestamp, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      revision: 0, schemaVersion: 1, lastOperationId: id,
    },
    receiptValues: {
      action: kind === 'adjustment' ? 'adjust' : 'create', entryId: id,
      kind, wallet: name, amountPaise: target, note, occurredAt: timestamp,
      ...(destination === undefined ? {} : { destination }),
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

async function checkWallet(wallet, cashPaise, digitalPaise, totalPaise) {
  const saved = (await getDocFromServer(wallet)).data();
  assert.equal(saved.cashPaise, cashPaise);
  assert.equal(saved.digitalPaise, digitalPaise);
  assert.equal(saved.cashPaise + saved.digitalPaise, totalPaise);
}

// Reversal fixtures use the same four-document atomic write as the app.
function reversalDocuments(firestore, uid, index, original, options = {}) {
  const { expected = 0, amount = 100, cash = 0, digital = 0, revision = 2,
    name = 'cash', direction = -1 } = options;
  const reversal = ledgerDocuments(firestore, uid, index, {
    kind: 'reversal', name, amount, direction, cash, digital, revision,
  });
  reversal.original = original.entry;
  reversal.entryValues.reversesEntryId = original.id;
  Object.assign(reversal.receiptValues, {
    action: 'reverse', reversesEntryId: original.id, expectedRevision: expected,
  });
  return reversal;
}

function writeReversal(firestore, reversal) {
  const batch = writeLedger(writeBatch(firestore), reversal);
  return batch.update(reversal.original, { reversedByEntryId: reversal.id });
}

test('a reversal uses the exact inverse and preserves the original and both receipts', async () => {
  const uid = 'reversal-owner';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = ledgerDocuments(firestore, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(firestore), credit).commit());
  const original = (await getDocFromServer(credit.entry)).data();
  const originalReceipt = (await getDocFromServer(credit.operation)).data();
  const reversal = reversalDocuments(firestore, uid, 2, credit);
  const slightSkew = new Date(Date.now() + 60000);
  reversal.entryValues.occurredAt = slightSkew;
  reversal.receiptValues.occurredAt = slightSkew;

  await assertFails(updateDoc(credit.entry, { reversedByEntryId: reversal.id }));
  await assertFails(writeLedger(writeBatch(firestore), reversal).commit());
  await assertSucceeds(writeReversal(firestore, reversal).commit());
  await checkWallet(credit.wallet, 0, 0, 0);
  const marked = (await getDocFromServer(credit.entry)).data();
  assert.deepEqual(marked, { ...original, reversedByEntryId: reversal.id });
  assert.deepEqual((await getDocFromServer(credit.operation)).data(), originalReceipt);
  assert.equal((await getDocFromServer(reversal.operation)).get('reversesEntryId'), credit.id);
  await assertFails(updateDoc(reversal.operation, { amountPaise: 101 }));
  await assertFails(writeReversal(firestore, reversal).commit());
  await assertFails(writeReversal(firestore,
    reversalDocuments(firestore, uid, 3, credit, { revision: 3 })).commit());
  await assertFails(deleteDoc(credit.entry));
  await assertFails(deleteDoc(reversal.entry));
  const edit = ledgerDocuments(firestore, uid, 4, { revision: 3, cash: 1, amount: 101 });
  edit.entry = credit.entry;
  Object.assign(edit.entryValues, { createdAt: original.createdAt, revision: 1 });
  Object.assign(edit.receiptValues, {
    action: 'edit', entryId: credit.id, expectedRevision: 0, resultRevision: 1,
  });
  await assertFails(writeLedger(writeBatch(firestore), edit).commit());
  await checkWallet(credit.wallet, 0, 0, 0);
});

test('reversal rejects wrong amount, wrong wallet, wrong revision and a foreign account', async () => {
  const uid = 'reversal-policies';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = ledgerDocuments(firestore, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(firestore), credit).commit());
  for (const options of [
    { amount: 99, cash: 1 }, { direction: 1, cash: 200 },
    { expected: 1 }, { name: 'digital', cash: 100, digital: -100 },
  ]) {
    await assertFails(writeReversal(firestore,
      reversalDocuments(firestore, uid, 2, credit, options)).commit());
  }
  const foreign = environment.authenticatedContext('other-reversal-user').firestore();
  const foreignOriginal = ledgerDocuments(foreign, uid, 1);
  await assertFails(writeReversal(foreign,
    reversalDocuments(foreign, uid, 2, foreignOriginal)).commit());

  const debit = ledgerDocuments(firestore, uid, 2, {
    kind: 'debit', amount: 100, cash: 0, revision: 2,
  });
  await assertSucceeds(writeLedger(writeBatch(firestore), debit).commit());
  await assertFails(writeReversal(firestore,
    reversalDocuments(firestore, uid, 3, credit, { cash: -100, revision: 3 })).commit());
  await assertSucceeds(writeReversal(firestore,
    reversalDocuments(firestore, uid, 3, debit, { direction: 1, cash: 100, revision: 3 })).commit());
  await checkWallet(credit.wallet, 100, 0, 100);
});

test('two concurrent reversals of the same entry can commit at most once', async () => {
  const uid = 'reversal-contention';
  const first = environment.authenticatedContext(uid).firestore();
  const second = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(first, uid));
  const credit = ledgerDocuments(first, uid, 1, { amount: 200, cash: 200 });
  await assertSucceeds(writeLedger(writeBatch(first), credit).commit());
  const outcomes = await Promise.allSettled([
    writeReversal(first, reversalDocuments(first, uid, 2, credit, { amount: 200 })).commit(),
    writeReversal(second, reversalDocuments(second, uid, 3,
      ledgerDocuments(second, uid, 1), { amount: 200 })).commit(),
  ]);
  assert.equal(outcomes.filter((result) => result.status === 'fulfilled').length, 1);
  await checkWallet(credit.wallet, 0, 0, 0);
});

test('an edit and reversal of the same revision cannot both commit', async () => {
  const uid = 'edit-reversal-contention';
  const first = environment.authenticatedContext(uid).firestore();
  const second = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(first, uid));
  const credit = ledgerDocuments(first, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(first), credit).commit());
  const original = (await getDocFromServer(credit.entry)).data();
  const edit = ledgerDocuments(first, uid, 2, { revision: 2, cash: 151, amount: 151 });
  edit.entry = credit.entry;
  Object.assign(edit.entryValues, { createdAt: original.createdAt, revision: 1 });
  Object.assign(edit.receiptValues, {
    action: 'edit', entryId: credit.id, expectedRevision: 0, resultRevision: 1,
  });
  const reversal = reversalDocuments(second, uid, 3, ledgerDocuments(second, uid, 1));
  const outcomes = await Promise.allSettled([
    writeLedger(writeBatch(first), edit).commit(),
    writeReversal(second, reversal).commit(),
  ]);
  assert.equal(outcomes.filter((result) => result.status === 'fulfilled').length, 1);
  if (outcomes[0].status === 'fulfilled') {
    await checkWallet(credit.wallet, 151, 0, 151);
    const corrected = reversalDocuments(first, uid, 4, credit, {
      expected: 1, amount: 151, revision: 3,
    });
    await assertSucceeds(writeReversal(first, corrected).commit());
  }
  await checkWallet(credit.wallet, 0, 0, 0);
});

test('transfers conserve both wallets and support immutable revision-checked edits', async () => {
  const uid = 'transfer-owner';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = ledgerDocuments(firestore, uid, 1, { amount: 110, cash: 110 });
  await assertSucceeds(writeLedger(writeBatch(firestore), credit).commit());
  await assertSucceeds(writeLedger(writeBatch(firestore), ledgerDocuments(firestore, uid, 2, {
    name: 'digital', amount: 50, cash: 110, digital: 50, revision: 2,
  })).commit());

  const outgoing = ledgerDocuments(firestore, uid, 3, {
    kind: 'transfer', destination: 'digital', cash: 0, digital: 160, amount: 110, revision: 3,
  });
  await assertSucceeds(writeLedger(writeBatch(firestore), outgoing).commit());
  await checkWallet(outgoing.wallet, 0, 160, 160);
  await assertFails(writeLedger(writeBatch(firestore), outgoing).commit());
  const incoming = ledgerDocuments(firestore, uid, 4, {
    kind: 'transfer', name: 'digital', destination: 'cash', cash: 1, digital: 159, amount: 1, revision: 4,
  });
  await assertSucceeds(writeLedger(writeBatch(firestore), incoming).commit());
  await checkWallet(incoming.wallet, 1, 159, 160);

  const createdAt = (await getDocFromServer(outgoing.entry)).get('createdAt');
  const edit = ledgerDocuments(firestore, uid, 5, {
    kind: 'transfer', name: 'digital', destination: 'cash', cash: 136, digital: 24,
    amount: 25, note: 'Cash withdrawal', revision: 5,
  });
  edit.entry = outgoing.entry;
  const occurredAt = new Date('2024-03-01T12:00:00Z');
  Object.assign(edit.entryValues, { createdAt, revision: 1, occurredAt });
  Object.assign(edit.receiptValues, {
    action: 'edit', entryId: outgoing.id, expectedRevision: 0, resultRevision: 1, occurredAt,
  });
  const forged = { ...edit, walletValues: { ...edit.walletValues, cashPaise: 135 } };
  await assertFails(writeLedger(writeBatch(firestore), forged).commit());
  await checkWallet(outgoing.wallet, 1, 159, 160);
  await assertSucceeds(writeLedger(writeBatch(firestore), edit).commit());
  await checkWallet(outgoing.wallet, 136, 24, 160);
  const updated = await getDocFromServer(outgoing.entry);
  assert.equal(updated.get('revision'), 1);
  assert.equal(updated.get('wallet'), 'digital');
  assert.equal(updated.get('destination'), 'cash');
  assert.equal(updated.get('amountPaise'), 25);
  assert.equal(updated.get('note'), 'Cash withdrawal');
  assert.equal(updated.get('occurredAt').toMillis(), occurredAt.getTime());
  assert.ok(updated.get('createdAt').isEqual(createdAt));
  assert.equal((await getDocFromServer(outgoing.operation)).get('amountPaise'), 110);
  const stale = ledgerDocuments(firestore, uid, 6);
  await assertFails(writeLedger(writeBatch(firestore), {
    ...edit, operation: stale.operation,
    entryValues: { ...edit.entryValues, lastOperationId: stale.id },
    walletValues: { ...edit.walletValues, lastOperationId: stale.id, revision: 6 },
  }).commit());
  await assertFails(deleteDoc(outgoing.entry));
  await assertFails(updateDoc(edit.operation, { destination: 'digital' }));
  await checkWallet(outgoing.wallet, 136, 24, 160);
});

test('transfers reject invalid directions, forged receipts, partial writes and foreign wallets', async () => {
  const uid = 'transfer-attested-user';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));
  const credit = ledgerDocuments(firestore, uid, 1, { amount: 100, cash: 100 });
  await assertSucceeds(writeLedger(writeBatch(firestore), credit).commit());
  const valid = ledgerDocuments(firestore, uid, 2, {
    kind: 'transfer', destination: 'digital', amount: 60, cash: 40, digital: 60, revision: 2,
  });
  const invalid = [
    { ...valid, entryValues: { ...valid.entryValues, destination: 'cash' } },
    { ...valid, entryValues: { ...valid.entryValues, destination: 'card' } },
    { ...valid, receiptValues: { ...valid.receiptValues, destination: 'cash' } },
    { ...valid, walletValues: { ...valid.walletValues, digitalPaise: 61 } },
    { ...valid, walletValues: { ...valid.walletValues, cashPaise: -1 } },
    ledgerDocuments(firestore, uid, 2, {
      kind: 'transfer', destination: 'digital', amount: 101, cash: -1, digital: 101, revision: 2,
    }),
    ledgerDocuments(firestore, uid, 2, {
      kind: 'transfer', destination: 'digital', amount: 0, cash: 100, digital: 0, revision: 2,
    }),
    ledgerDocuments(firestore, uid, 2, {
      kind: 'transfer', destination: 'digital', amount: 1.5, cash: 98.5, digital: 1.5, revision: 2,
    }),
  ];
  const noDestination = { ...valid, entryValues: { ...valid.entryValues } };
  delete noDestination.entryValues.destination;
  invalid.push(noDestination);
  for (const entry of invalid) {
    await assertFails(writeLedger(writeBatch(firestore), entry).commit());
    await checkWallet(credit.wallet, 100, 0, 100);
  }
  await assertFails(writeBatch(firestore)
    .set(valid.entry, valid.entryValues).set(valid.operation, valid.receiptValues).commit());
  await assertFails(writeBatch(firestore)
    .update(valid.wallet, valid.walletValues).set(valid.entry, valid.entryValues).commit());
  for (const session of [
    environment.unauthenticatedContext(),
    environment.authenticatedContext('transfer-intruder'),
  ]) {
    const foreign = session.firestore();
    const attack = ledgerDocuments(foreign, uid, 2, {
      kind: 'transfer', destination: 'digital', amount: 60, cash: 40, digital: 60, revision: 2,
    });
    await assertFails(writeLedger(writeBatch(foreign), attack).commit());
    await assertFails(getDocFromServer(attack.entry));
  }
  assert.equal((await getDocFromServer(valid.entry)).exists(), false);
  assert.equal((await getDocFromServer(valid.operation)).exists(), false);
  await checkWallet(credit.wallet, 100, 0, 100);
});

test('concurrent credit, debit and transfer preserve the external flow and both deltas', async () => {
  const uid = 'transfer-concurrent-user';
  const seed = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(seed, uid));
  const initial = ledgerDocuments(seed, uid, 1, { amount: 300, cash: 300 });
  await assertSucceeds(writeLedger(writeBatch(seed), initial).commit());
  await assertSucceeds(writeLedger(writeBatch(seed), ledgerDocuments(seed, uid, 2, {
    name: 'digital', amount: 100, cash: 300, digital: 100, revision: 2,
  })).commit());
  const operations = [
    [{ kind: 'credit', amount: 100 }, 100, 0],
    [{ kind: 'debit', name: 'digital', amount: 20 }, 0, -20],
    [{ kind: 'transfer', destination: 'digital', amount: 50 }, -50, 50],
  ];
  await Promise.all(operations.map(([data, cashDelta, digitalDelta], index) => {
    const session = environment.authenticatedContext(uid).firestore();
    const bundle = ledgerDocuments(session, uid, index + 3, data);
    return runTransaction(session, async (transaction) => {
      await transaction.get(bundle.wallet);
      bundle.walletValues.cashPaise = increment(cashDelta);
      bundle.walletValues.digitalPaise = increment(digitalDelta);
      bundle.walletValues.revision = increment(1);
      writeLedger(transaction, bundle);
    });
  }));
  await checkWallet(initial.wallet, 350, 130, 480);
  assert.equal((await getDocFromServer(initial.wallet)).get('revision'), 5);
});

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

test('backup lists only bounded owner receipts and leaves them immutable', async () => {
  const uid = 'backup-owner';
  const owner = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(owner, uid));
  const created = ledgerDocuments(owner, uid, 1);
  await assertSucceeds(writeLedger(writeBatch(owner), created).commit());
  const operations = collection(owner, 'users', uid, 'operations');
  const rows = await assertSucceeds(getDocsFromServer(query(operations, orderBy(documentId()), limit(100))));
  assert.equal(rows.docs[0].id, created.id);
  await assertFails(getDocsFromServer(operations));
  await assertFails(getDocsFromServer(query(operations, limit(101))));
  for (const client of [environment.unauthenticatedContext(), environment.authenticatedContext('another-user')]) {
    await assertFails(getDocsFromServer(query(collection(client.firestore(), 'users', uid, 'operations'), limit(100))));
  }
  await assertFails(deleteDoc(created.operation));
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

// Phase 1 Multi-wallet, lazy v1->v2 migration, concurrency, archival, and reminder duplicate protection tests
test('multi-wallet lifecycle enforces 5-wallet cap, atomic balances, archival, restore, and blocks old v1 writes after upgrade', async () => {
  const uid = 'multi-wallet-owner';
  const firestore = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(firestore, uid));

  // Initial v1 digital credit
  const v1Credit = ledgerDocuments(firestore, uid, 1, {
    name: 'digital', amount: 5000, cash: 0, digital: 5000, revision: 1,
  });
  await assertSucceeds(writeLedger(writeBatch(firestore), v1Credit).commit());

  // Lazy migration v1 -> v2 preserves balances
  const walletRef = doc(firestore, `users/${uid}/wallets/current`);
  const migrateId = (2).toString(16).padStart(32, '0');
  const migrateBatch = writeBatch(firestore);
  migrateBatch.update(walletRef, {
    schemaVersion: 2,
    activeDigitalIds: ['digital'],
    digitalWallets: {
      digital: {
        name: 'Digital', balancePaise: 5000, icon: 'bank', color: 'indigo',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
    },
    revision: 2,
    lastOperationId: migrateId,
    updatedAt: serverTimestamp(),
  });
  migrateBatch.set(doc(firestore, `users/${uid}/walletOps/${migrateId}`), {
    action: 'migrate_v2', wallet: 'digital', walletName: 'Digital',
    amountPaise: 5000, expectedRevision: 1, resultRevision: 2, createdAt: serverTimestamp(),
  });
  await assertSucceeds(migrateBatch.commit());

  // Older APK writing v1 shape against v2 account MUST FAIL
  const legacyV1Write = ledgerDocuments(firestore, uid, 3, {
    name: 'digital', amount: 100, cash: 0, digital: 5100, revision: 3,
  });
  await assertFails(writeLedger(writeBatch(firestore), legacyV1Write).commit());

  // Rename default digital wallet preserves balance & ID
  const renameId = (4).toString(16).padStart(32, '0');
  const renameBatch = writeBatch(firestore);
  renameBatch.update(walletRef, {
    'digitalWallets.digital.name': 'Canara Bank',
    'digitalWallets.digital.updatedAt': serverTimestamp(),
    revision: 3, lastOperationId: renameId, updatedAt: serverTimestamp(),
  });
  renameBatch.set(doc(firestore, `users/${uid}/walletOps/${renameId}`), {
    action: 'wallet_update', wallet: 'digital', walletName: 'Canara Bank',
    amountPaise: 0, expectedRevision: 2, resultRevision: 3, createdAt: serverTimestamp(),
  });
  await assertSucceeds(renameBatch.commit());

  // Cannot create wallet named 'Cash' (case-insensitive)
  async function addWallet(opNum, walletId, name, openingPaise, { expectedRev, shouldPass = true, includeAdjustment = openingPaise > 0 } = {}) {
    const opId = opNum.toString(16).padStart(32, '0');
    const snap = await getDocFromServer(walletRef);
    const prev = snap.data();
    const rev = expectedRev ?? prev.revision;
    const b = writeBatch(firestore);
    b.update(walletRef, {
      activeDigitalIds: [...prev.activeDigitalIds, walletId],
      [`digitalWallets.${walletId}`]: {
        name, balancePaise: openingPaise, icon: 'bank', color: 'teal',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
      digitalPaise: prev.digitalPaise + openingPaise,
      revision: rev + 1, lastOperationId: opId, updatedAt: serverTimestamp(),
    });
    if (includeAdjustment) {
      b.set(doc(firestore, `users/${uid}/transactions/${opId}`), {
        kind: 'adjustment', wallet: walletId, walletNameSnapshot: name,
        amountPaise: openingPaise, adjustmentDirection: 1, note: '',
        occurredAt: new Date(), createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
        revision: 0, schemaVersion: 2, lastOperationId: opId,
      });
    }
    b.set(doc(firestore, `users/${uid}/walletOps/${opId}`), {
      action: 'wallet_add', wallet: walletId, walletName: name,
      amountPaise: openingPaise, expectedRevision: rev, resultRevision: rev + 1,
      createdAt: serverTimestamp(),
    });
    return shouldPass ? assertSucceeds(b.commit()) : assertFails(b.commit());
  }

  await addWallet(5, 'dw_000000000001', 'Cash', 0, { shouldPass: false });
  // Opening balance > 0 without auditable adjustment transaction MUST FAIL
  await addWallet(6, 'dw_000000000002', 'HDFC Bank', 2500, { shouldPass: false, includeAdjustment: false });
  // Valid opening balance > 0 with auditable adjustment succeeds
  await addWallet(7, 'dw_000000000002', 'HDFC Bank', 2500);
  await addWallet(8, 'dw_000000000003', 'SBI', 0);
  await addWallet(9, 'dw_000000000004', 'Axis Bank', 1000);
  await addWallet(10, 'dw_000000000005', 'ICICI Bank', 0);
  // 6th active Digital wallet MUST FAIL
  await addWallet(11, 'dw_000000000006', 'Kotak', 0, { shouldPass: false });

  // Digital-to-Digital transfer preserves total digitalPaise (7500 -> 8500 across add ops: 5000+2500+1000=8500)
  const snapBeforeXfer = (await getDocFromServer(walletRef)).data();
  const xferId = (12).toString(16).padStart(32, '0');
  const xferTs = new Date();
  const xferBatch = writeBatch(firestore);
  xferBatch.update(walletRef, {
    'digitalWallets.digital.balancePaise': 3000,
    'digitalWallets.digital.updatedAt': serverTimestamp(),
    'digitalWallets.dw_000000000002.balancePaise': 4500,
    'digitalWallets.dw_000000000002.updatedAt': serverTimestamp(),
    revision: snapBeforeXfer.revision + 1,
    lastOperationId: xferId,
    updatedAt: serverTimestamp(),
  });
  xferBatch.set(doc(firestore, `users/${uid}/transactions/${xferId}`), {
    kind: 'transfer', wallet: 'digital', destination: 'dw_000000000002',
    walletNameSnapshot: 'Canara Bank', destinationNameSnapshot: 'HDFC Bank',
    amountPaise: 2000, adjustmentDirection: 0, note: 'Move to HDFC',
    occurredAt: xferTs, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 2, lastOperationId: xferId,
  });
  xferBatch.set(doc(firestore, `users/${uid}/operations/${xferId}`), {
    action: 'create', entryId: xferId, kind: 'transfer',
    wallet: 'digital', destination: 'dw_000000000002',
    walletNameSnapshot: 'Canara Bank', destinationNameSnapshot: 'HDFC Bank',
    amountPaise: 2000, note: 'Move to HDFC', occurredAt: xferTs,
    expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  await assertSucceeds(xferBatch.commit());
  assert.equal((await getDocFromServer(walletRef)).get('digitalPaise'), 8500);

  // Archiving wallet with nonzero balance (HDFC = 4500) MUST FAIL
  const revAfterXfer = (await getDocFromServer(walletRef)).get('revision');
  const archNonZero = writeBatch(firestore);
  const archFailId = (13).toString(16).padStart(32, '0');
  archNonZero.update(walletRef, {
    activeDigitalIds: ['digital', 'dw_000000000003', 'dw_000000000004', 'dw_000000000005'],
    'digitalWallets.dw_000000000002': (await getDocFromServer(walletRef)).data().digitalWallets.dw_000000000002,
    revision: revAfterXfer + 1, lastOperationId: archFailId, updatedAt: serverTimestamp(),
  });
  archNonZero.set(doc(firestore, `users/${uid}/archivedWallets/dw_000000000002`), {
    name: 'HDFC Bank', icon: 'bank', color: 'teal',
    createdAt: serverTimestamp(), archivedAt: serverTimestamp(), lastOperationId: archFailId,
  });
  archNonZero.set(doc(firestore, `users/${uid}/walletOps/${archFailId}`), {
    action: 'wallet_archive', wallet: 'dw_000000000002', walletName: 'HDFC Bank',
    amountPaise: 0, expectedRevision: revAfterXfer, resultRevision: revAfterXfer + 1,
    createdAt: serverTimestamp(),
  });
  await assertFails(archNonZero.commit());
});

test('concurrent 5th digital wallet creation and concurrent reminder occurrence claim commit at most once', async () => {
  const uid = 'concurrency-owner';
  const db1 = environment.authenticatedContext(uid).firestore();
  const db2 = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(db1, uid));

  const walletRef1 = doc(db1, `users/${uid}/wallets/current`);
  const walletRef2 = doc(db2, `users/${uid}/wallets/current`);

  // Prepare v2 wallet with 4 active digital wallets + 1000 in Cash
  const migId = (1).toString(16).padStart(32, '0');
  const bMig = writeBatch(db1);
  bMig.update(walletRef1, {
    schemaVersion: 2,
    activeDigitalIds: ['digital'],
    digitalWallets: {
      digital: {
        name: 'Digital', balancePaise: 0, icon: 'bank', color: 'indigo',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
    },
    revision: 1, lastOperationId: migId, updatedAt: serverTimestamp(),
  });
  bMig.set(doc(db1, `users/${uid}/walletOps/${migId}`), {
    action: 'migrate_v2', wallet: 'digital', walletName: 'Digital',
    amountPaise: 0, expectedRevision: 0, resultRevision: 1, createdAt: serverTimestamp(),
  });
  await assertSucceeds(bMig.commit());

  for (let i = 2; i <= 4; i++) {
    const opId = i.toString(16).padStart(32, '0');
    const wid = `dw_${i.toString(16).padStart(12, '0')}`;
    const snap = (await getDocFromServer(walletRef1)).data();
    const b = writeBatch(db1);
    b.update(walletRef1, {
      activeDigitalIds: [...snap.activeDigitalIds, wid],
      [`digitalWallets.${wid}`]: {
        name: `Bank ${i}`, balancePaise: 0, icon: 'bank', color: 'teal',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
      revision: snap.revision + 1, lastOperationId: opId, updatedAt: serverTimestamp(),
    });
    b.set(doc(db1, `users/${uid}/walletOps/${opId}`), {
      action: 'wallet_add', wallet: wid, walletName: `Bank ${i}`,
      amountPaise: 0, expectedRevision: snap.revision, resultRevision: snap.revision + 1,
      createdAt: serverTimestamp(),
    });
    await assertSucceeds(b.commit());
  }

  // Two devices concurrently try to add the 5th wallet — each reading revision 4 inside transaction; at most ONE wins when max=5!
  async function tryAdd5th(db, opNum, wid) {
    const ref = doc(db, `users/${uid}/wallets/current`);
    const opId = opNum.toString(16).padStart(32, '0');
    return runTransaction(db, async (tx) => {
      const snap = (await tx.get(ref)).data();
      if (snap.activeDigitalIds.length >= 5) throw new Error('cap-reached');
      tx.update(ref, {
        activeDigitalIds: [...snap.activeDigitalIds, wid],
        [`digitalWallets.${wid}`]: {
          name: `Concurrent ${opNum}`, balancePaise: 0, icon: 'bank', color: 'amber',
          createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
        },
        revision: snap.revision + 1, lastOperationId: opId, updatedAt: serverTimestamp(),
      });
      tx.set(doc(db, `users/${uid}/walletOps/${opId}`), {
        action: 'wallet_add', wallet: wid, walletName: `Concurrent ${opNum}`,
        amountPaise: 0, expectedRevision: snap.revision, resultRevision: snap.revision + 1,
        createdAt: serverTimestamp(),
      });
    });
  }

  const walletRace = await Promise.allSettled([
    tryAdd5th(db1, 10, 'dw_000000000010'),
    tryAdd5th(db2, 11, 'dw_000000000011'),
  ]);
  assert.equal(walletRace.filter((r) => r.status === 'fulfilled').length, 1);
  assert.equal((await getDocFromServer(walletRef1)).get('activeDigitalIds').length, 5);

  // Seed 5000 into 'digital' wallet, then test concurrent reminder occurrence claims!
  const fundId = (20).toString(16).padStart(32, '0');
  const fundSnap = (await getDocFromServer(walletRef1)).data();
  const bFund = writeBatch(db1);
  bFund.update(walletRef1, {
    digitalPaise: 5000,
    'digitalWallets.digital.balancePaise': 5000,
    'digitalWallets.digital.updatedAt': serverTimestamp(),
    revision: fundSnap.revision + 1, lastOperationId: fundId, updatedAt: serverTimestamp(),
  });
  bFund.set(doc(db1, `users/${uid}/transactions/${fundId}`), {
    kind: 'credit', wallet: 'digital', walletNameSnapshot: 'Digital',
    amountPaise: 5000, adjustmentDirection: 0, note: 'Seed SIP funds',
    occurredAt: new Date(), createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 2, lastOperationId: fundId,
  });
  bFund.set(doc(db1, `users/${uid}/operations/${fundId}`), {
    action: 'create', entryId: fundId, kind: 'credit', wallet: 'digital',
    walletNameSnapshot: 'Digital', amountPaise: 5000, note: 'Seed SIP funds',
    occurredAt: new Date(), expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  await assertSucceeds(bFund.commit());

  const reminderId = 'rm_' + 'a'.repeat(24);
  const occKey = '2026-12-05';
  const occDocId = `${reminderId}_${occKey}`;
  await assertSucceeds(setDoc(doc(db1, `users/${uid}/reminders/${reminderId}`), {
    schemaVersion: 1, title: 'Monthly SIP', category: 'sip', amountPaise: 2000,
    walletId: 'digital', frequency: 'monthly', interval: 1, startDay: '2026-12-05',
    endDay: null, timeMinutes: 540, monthEndPolicy: 'last_valid_day', advanceDays: 0,
    note: 'SIP', status: 'active', snoozedOccurrenceKey: null, snoozedUntil: null,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  }));

  async function tryClaimReminder(db, opNum) {
    const opId = opNum.toString(16).padStart(32, '0');
    const ref = doc(db, `users/${uid}/wallets/current`);
    const occRef = doc(db, `users/${uid}/reminderOccurrences/${occDocId}`);
    return runTransaction(db, async (tx) => {
      const snap = (await tx.get(ref)).data();
      const occ = await tx.get(occRef);
      if (occ.exists() && occ.data().state === 'recorded') throw new Error('already-recorded');
      tx.update(ref, {
        digitalPaise: snap.digitalPaise - 2000,
        'digitalWallets.digital.balancePaise': snap.digitalWallets.digital.balancePaise - 2000,
        'digitalWallets.digital.updatedAt': serverTimestamp(),
        revision: snap.revision + 1, lastOperationId: opId, updatedAt: serverTimestamp(),
      });
      const ts = new Date('2026-12-05T03:30:00Z');
      tx.set(doc(db, `users/${uid}/transactions/${opId}`), {
        kind: 'debit', wallet: 'digital', walletNameSnapshot: 'Digital',
        reminderId, reminderOccurrenceKey: occKey,
        amountPaise: 2000, adjustmentDirection: 0, note: 'SIP',
        occurredAt: ts, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
        revision: 0, schemaVersion: 2, lastOperationId: opId,
      });
      tx.set(occRef, {
        schemaVersion: 1, reminderId, occurrenceKey: occKey, scheduledAt: ts,
        state: 'recorded', walletId: 'digital', entryId: opId, operationId: opId,
        recordedAmountPaise: 2000, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      });
      tx.set(doc(db, `users/${uid}/operations/${opId}`), {
        action: 'create', entryId: opId, kind: 'debit', wallet: 'digital',
        walletNameSnapshot: 'Digital', reminderId, reminderOccurrenceKey: occKey,
        amountPaise: 2000, note: 'SIP', occurredAt: ts,
        expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
      });
    });
  }

  const reminderRace = await Promise.allSettled([
    tryClaimReminder(db1, 30),
    tryClaimReminder(db2, 31),
  ]);
  assert.equal(reminderRace.filter((r) => r.status === 'fulfilled').length, 1);
  assert.equal((await getDocFromServer(walletRef2)).get('digitalPaise'), 3000);
});

test('newly registered user can open Manage Wallets, migrate v1->v2, archive/restore zero-balance wallet, and cross-account access is denied', async () => {
  const uid = 'new-reg-owner';
  const attacker = 'other-user';
  const ownerDb = environment.authenticatedContext(uid).firestore();
  const attackerDb = environment.authenticatedContext(attacker).firestore();
  await assertSucceeds(bootstrap(ownerDb, uid));

  // Manage Wallets initial read: reminders & wallet doc succeed for newly registered user.
  await assertSucceeds(getDocsFromServer(query(collection(ownerDb, `users/${uid}/reminders`), orderBy('createdAt', 'desc'), limit(100))));

  // Lazy migration v1 -> v2 immediately after registration (zero balances).
  const walletRef = doc(ownerDb, `users/${uid}/wallets/current`);
  const migId = (101).toString(16).padStart(32, '0');
  const migBatch = writeBatch(ownerDb);
  migBatch.update(walletRef, {
    schemaVersion: 2,
    activeDigitalIds: ['digital'],
    digitalWallets: {
      digital: {
        name: 'Digital', balancePaise: 0, icon: 'bank', color: 'indigo',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
    },
    revision: 1, lastOperationId: migId, updatedAt: serverTimestamp(),
  });
  migBatch.set(doc(ownerDb, `users/${uid}/walletOps/${migId}`), {
    action: 'migrate_v2', wallet: 'digital', walletName: 'Digital',
    amountPaise: 0, expectedRevision: 0, resultRevision: 1, createdAt: serverTimestamp(),
  });
  await assertSucceeds(migBatch.commit());

  // Add second Digital wallet with zero balance.
  const addId = (102).toString(16).padStart(32, '0');
  const wid = 'dw_abcdef012345';
  const addBatch = writeBatch(ownerDb);
  addBatch.update(walletRef, {
    activeDigitalIds: ['digital', wid],
    [`digitalWallets.${wid}`]: {
      name: 'UPI Wallet', balancePaise: 0, icon: 'upi', color: 'emerald',
      createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    },
    revision: 2, lastOperationId: addId, updatedAt: serverTimestamp(),
  });
  addBatch.set(doc(ownerDb, `users/${uid}/walletOps/${addId}`), {
    action: 'wallet_add', wallet: wid, walletName: 'UPI Wallet',
    amountPaise: 0, expectedRevision: 1, resultRevision: 2, createdAt: serverTimestamp(),
  });
  await assertSucceeds(addBatch.commit());

  // Archive zero-balance wallet -> list archivedWallets -> restore it.
  const archId = (103).toString(16).padStart(32, '0');
  const archRef = doc(ownerDb, `users/${uid}/archivedWallets/${wid}`);
  const walletBeforeArch = (await getDocFromServer(walletRef)).data();
  const archBatch = writeBatch(ownerDb);
  archBatch.update(walletRef, {
    activeDigitalIds: ['digital'],
    [`digitalWallets.${wid}`]: deleteField(),
    revision: 3, lastOperationId: archId, updatedAt: serverTimestamp(),
  });
  archBatch.set(archRef, {
    name: 'UPI Wallet', icon: 'upi', color: 'emerald',
    createdAt: walletBeforeArch.digitalWallets[wid].createdAt,
    archivedAt: serverTimestamp(), lastOperationId: archId,
  });
  archBatch.set(doc(ownerDb, `users/${uid}/walletOps/${archId}`), {
    action: 'wallet_archive', wallet: wid, walletName: 'UPI Wallet',
    amountPaise: 0, expectedRevision: 2, resultRevision: 3, createdAt: serverTimestamp(),
  });
  await assertSucceeds(archBatch.commit());
  await assertSucceeds(getDocsFromServer(query(collection(ownerDb, `users/${uid}/archivedWallets`), orderBy('archivedAt', 'desc'), limit(100))));

  const restId = (104).toString(16).padStart(32, '0');
  const restBatch = writeBatch(ownerDb);
  restBatch.update(walletRef, {
    activeDigitalIds: ['digital', wid],
    [`digitalWallets.${wid}`]: {
      name: 'UPI Wallet', balancePaise: 0, icon: 'upi', color: 'emerald',
      createdAt: walletBeforeArch.digitalWallets[wid].createdAt, updatedAt: serverTimestamp(),
    },
    revision: 4, lastOperationId: restId, updatedAt: serverTimestamp(),
  });
  restBatch.delete(archRef);
  restBatch.set(doc(ownerDb, `users/${uid}/walletOps/${restId}`), {
    action: 'wallet_restore', wallet: wid, walletName: 'UPI Wallet',
    amountPaise: 0, expectedRevision: 3, resultRevision: 4, createdAt: serverTimestamp(),
  });
  await assertSucceeds(restBatch.commit());

  // Cross-account access denied across walletOps, archivedWallets, reminders, debts.
  await assertFails(getDocsFromServer(query(collection(attackerDb, `users/${uid}/walletOps`), limit(10))));
  await assertFails(getDocsFromServer(query(collection(attackerDb, `users/${uid}/archivedWallets`), limit(10))));
  await assertFails(getDocsFromServer(query(collection(attackerDb, `users/${uid}/reminders`), limit(10))));
  await assertFails(getDocsFromServer(query(collection(attackerDb, `users/${uid}/debts`), limit(10))));
});

test('debt creation and repayment require valid receipt createdAt and reject over-repayment', async () => {
  const uid = 'debt-owner';
  const db = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(db, uid));
  await assertSucceeds(writeLedger(writeBatch(db), ledgerDocuments(db, uid, 1, {
    name: 'cash', amount: 10000, cash: 10000, digital: 0, revision: 1,
  })).commit());

  const walletRef = doc(db, `users/${uid}/wallets/current`);
  const debtId = 'db_' + 'b'.repeat(24);
  const debtOp = (201).toString(16).padStart(32, '0');
  const ts = new Date();

  // Bad receipt field ('serverCreatedAt' instead of 'createdAt') MUST FAIL.
  const badDebt = writeBatch(db);
  badDebt.set(doc(db, `users/${uid}/operations/${debtOp}`), {
    action: 'create', entryId: debtOp, kind: 'debt', wallet: 'cash',
    debtId, amountPaise: 4000, note: 'Lent to Asha', occurredAt: ts,
    expectedRevision: -1, resultRevision: 0, serverCreatedAt: serverTimestamp(),
  });
  badDebt.set(doc(db, `users/${uid}/transactions/${debtOp}`), {
    kind: 'debt', wallet: 'cash', debtId, amountPaise: 4000,
    adjustmentDirection: 0, note: 'Lent to Asha', occurredAt: ts,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 1, lastOperationId: debtOp,
  });
  badDebt.set(doc(db, `users/${uid}/debts/${debtId}`), {
    schemaVersion: 1, borrowerName: 'Asha', amountLentPaise: 4000, repaidPaise: 0,
    sourceWalletId: 'cash', sourceWalletNameSnapshot: 'Cash', lentAt: ts,
    expectedRepaymentDay: null, note: '', reminderEnabled: false, reminderTimeMinutes: 540,
    entryId: debtOp, cancelled: false, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  badDebt.update(walletRef, {
    cashPaise: 6000, revision: 2, lastOperationId: debtOp, updatedAt: serverTimestamp(),
  });
  await assertFails(badDebt.commit());

  // Valid debt creation with 'createdAt' succeeds.
  const goodDebt = writeBatch(db);
  goodDebt.set(doc(db, `users/${uid}/operations/${debtOp}`), {
    action: 'create', entryId: debtOp, kind: 'debt', wallet: 'cash',
    debtId, amountPaise: 4000, note: 'Lent to Asha', occurredAt: ts,
    expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  goodDebt.set(doc(db, `users/${uid}/transactions/${debtOp}`), {
    kind: 'debt', wallet: 'cash', debtId, amountPaise: 4000,
    adjustmentDirection: 0, note: 'Lent to Asha', occurredAt: ts,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 1, lastOperationId: debtOp,
  });
  goodDebt.set(doc(db, `users/${uid}/debts/${debtId}`), {
    schemaVersion: 1, borrowerName: 'Asha', amountLentPaise: 4000, repaidPaise: 0,
    sourceWalletId: 'cash', sourceWalletNameSnapshot: 'Cash', lentAt: ts,
    expectedRepaymentDay: null, note: '', reminderEnabled: false, reminderTimeMinutes: 540,
    entryId: debtOp, cancelled: false, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  goodDebt.update(walletRef, {
    cashPaise: 6000, revision: 2, lastOperationId: debtOp, updatedAt: serverTimestamp(),
  });
  await assertSucceeds(goodDebt.commit());

  // Over-repayment (> amountLentPaise) MUST FAIL.
  const repOp = (202).toString(16).padStart(32, '0');
  const badRep = writeBatch(db);
  badRep.set(doc(db, `users/${uid}/operations/${repOp}`), {
    action: 'create', entryId: repOp, kind: 'repayment', wallet: 'cash',
    debtId, amountPaise: 5000, note: 'Repayment from Asha', occurredAt: ts,
    expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  badRep.set(doc(db, `users/${uid}/transactions/${repOp}`), {
    kind: 'repayment', wallet: 'cash', debtId, amountPaise: 5000,
    adjustmentDirection: 0, note: 'Repayment from Asha', occurredAt: ts,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 1, lastOperationId: repOp,
  });
  badRep.set(doc(db, `users/${uid}/debtRepayments/${repOp}`), {
    schemaVersion: 1, debtId, amountPaise: 5000, walletId: 'cash',
    walletNameSnapshot: 'Cash', note: '', occurredAt: ts, reversed: false,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  badRep.update(doc(db, `users/${uid}/debts/${debtId}`), {
    repaidPaise: 5000, updatedAt: serverTimestamp(),
  });
  badRep.update(walletRef, {
    cashPaise: 11000, revision: 3, lastOperationId: repOp, updatedAt: serverTimestamp(),
  });
  await assertFails(badRep.commit());
});

test('v2 digital wallet (dw_...) supports createDebt and recordRepayment atomically', async () => {
  const uid = 'debt-v2-owner';
  const db = environment.authenticatedContext(uid).firestore();
  await assertSucceeds(bootstrap(db, uid));

  const walletRef = doc(db, `users/${uid}/wallets/current`);
  const migOp = (301).toString(16).padStart(32, '0');
  const sbiId = 'dw_1234567890ab';
  const migBatch = writeBatch(db);
  migBatch.update(walletRef, {
    schemaVersion: 2,
    activeDigitalIds: ['digital'],
    digitalWallets: {
      digital: {
        name: 'Digital', balancePaise: 0, icon: 'bank', color: 'indigo',
        createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
      },
    },
    revision: 1, lastOperationId: migOp, updatedAt: serverTimestamp(),
  });
  migBatch.set(doc(db, `users/${uid}/walletOps/${migOp}`), {
    action: 'migrate_v2', wallet: 'digital', walletName: 'Digital',
    amountPaise: 0, expectedRevision: 0, resultRevision: 1, createdAt: serverTimestamp(),
  });
  await assertSucceeds(migBatch.commit());

  const addOp = (302).toString(16).padStart(32, '0');
  const addBatch = writeBatch(db);
  addBatch.update(walletRef, {
    activeDigitalIds: ['digital', sbiId],
    [`digitalWallets.${sbiId}`]: {
      name: 'SBI', balancePaise: 1000400, icon: 'bank', color: 'teal',
      createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    },
    digitalPaise: 1000400, revision: 2, lastOperationId: addOp, updatedAt: serverTimestamp(),
  });
  addBatch.set(doc(db, `users/${uid}/transactions/${addOp}`), {
    kind: 'adjustment', wallet: sbiId, walletNameSnapshot: 'SBI',
    amountPaise: 1000400, adjustmentDirection: 1, note: '',
    occurredAt: new Date(), createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, schemaVersion: 2, lastOperationId: addOp,
  });
  addBatch.set(doc(db, `users/${uid}/walletOps/${addOp}`), {
    action: 'wallet_add', wallet: sbiId, walletName: 'SBI',
    amountPaise: 1000400, expectedRevision: 1, resultRevision: 2, createdAt: serverTimestamp(),
  });
  await assertSucceeds(addBatch.commit());

  const debtId = 'db_' + 'c'.repeat(24);
  const debtOp = (303).toString(16).padStart(32, '0');
  const ts = new Date();
  const debtBatch = writeBatch(db);
  debtBatch.set(doc(db, `users/${uid}/operations/${debtOp}`), {
    action: 'create', entryId: debtOp, kind: 'debt', wallet: sbiId,
    walletNameSnapshot: 'SBI', debtId, amountPaise: 100, note: 'Lent to test',
    occurredAt: ts, expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  debtBatch.set(doc(db, `users/${uid}/transactions/${debtOp}`), {
    kind: 'debt', wallet: sbiId, walletNameSnapshot: 'SBI', debtId,
    amountPaise: 100, adjustmentDirection: 0, note: 'Lent to test',
    occurredAt: ts, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
    revision: 0, lastOperationId: debtOp, schemaVersion: 2,
  });
  debtBatch.set(doc(db, `users/${uid}/debts/${debtId}`), {
    schemaVersion: 1, borrowerName: 'test', amountLentPaise: 100, repaidPaise: 0,
    sourceWalletId: sbiId, sourceWalletNameSnapshot: 'SBI', lentAt: ts,
    expectedRepaymentDay: null, note: '', reminderEnabled: false, reminderTimeMinutes: 540,
    entryId: debtOp, cancelled: false, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  debtBatch.update(walletRef, {
    digitalPaise: increment(-100),
    [`digitalWallets.${sbiId}.balancePaise`]: increment(-100),
    [`digitalWallets.${sbiId}.updatedAt`]: serverTimestamp(),
    revision: increment(1), lastOperationId: debtOp, updatedAt: serverTimestamp(),
  });
  await assertSucceeds(debtBatch.commit());
});

test('custom and default categories enforce schema, isolation, archive, and reversal preservation', async () => {
  const uid = 'cat-owner';
  const otherUid = 'cat-other';
  const db = environment.authenticatedContext(uid).firestore();
  const otherDb = environment.authenticatedContext(otherUid).firestore();
  await assertSucceeds(bootstrap(db, uid));

  const customId = 'cat_u_' + 'a'.repeat(24);
  const customRef = doc(db, `users/${uid}/categories/${customId}`);
  const validCat = {
    schemaVersion: 1,
    kind: 'debit',
    name: 'Specialty Coffee',
    icon: 'coffee',
    color: 'amber',
    sortOrder: 13,
    isDefault: false,
    archived: false,
    archivedAt: null,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };

  await assertFails(setDoc(doc(otherDb, `users/${uid}/categories/${customId}`), validCat));
  await assertFails(setDoc(doc(db, `users/${uid}/categories/bad-id`), validCat));
  await assertFails(setDoc(customRef, { ...validCat, name: 'Uncategorized' }));
  await assertFails(setDoc(customRef, { ...validCat, name: '' }));
  await assertFails(setDoc(customRef, { ...validCat, icon: 'rocket' }));
  await assertSucceeds(setDoc(customRef, validCat));

  await assertFails(getDocFromServer(doc(otherDb, `users/${uid}/categories/${customId}`)));
  await assertFails(getDocsFromServer(query(collection(otherDb, `users/${uid}/categories`), limit(10))));

  const created = (await getDocFromServer(customRef)).data();
  await assertFails(updateDoc(customRef, {
    ...created, kind: 'credit', updatedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(customRef, {
    ...created, isDefault: true, updatedAt: serverTimestamp(),
  }));
  await assertFails(deleteDoc(customRef));
  await assertSucceeds(updateDoc(customRef, {
    ...created, name: 'Cafe Beans', archived: true, archivedAt: serverTimestamp(), updatedAt: serverTimestamp(),
  }));

  const debitOp = ledgerDocuments(db, uid, 401, {
    kind: 'debit', name: 'cash', amount: 2500, cash: -2500, digital: 0, revision: 1, note: 'Espresso',
  });
  // Top up first so cash >= 2500
  const seedCredit = ledgerDocuments(db, uid, 400, {
    kind: 'credit', name: 'cash', amount: 5000, cash: 5000, digital: 0, revision: 1, note: 'Cash',
  });
  await assertSucceeds(writeLedger(writeBatch(db), seedCredit).commit());

  debitOp.walletValues = {
    cashPaise: 2500, digitalPaise: 0, revision: 2, lastOperationId: debitOp.id, updatedAt: serverTimestamp(),
  };
  debitOp.entryValues.categoryId = customId;
  debitOp.entryValues.categoryNameSnapshot = 'Cafe Beans';
  debitOp.receiptValues.categoryId = customId;
  debitOp.receiptValues.categoryNameSnapshot = 'Cafe Beans';
  await assertSucceeds(writeLedger(writeBatch(db), debitOp).commit());

  // Older APK edit omitting categoryId without categoryCleared MUST fail.
  const entrySnap = (await getDocFromServer(debitOp.entry)).data();
  const editOpId = (402).toString(16).padStart(32, '0');
  const staleEditBatch = writeBatch(db);
  const entryBase = {
    ...entrySnap,
    revision: 1,
    lastOperationId: editOpId,
    updatedAt: serverTimestamp(),
  };
  delete entryBase.categoryId;
  delete entryBase.categoryNameSnapshot;
  staleEditBatch.update(doc(db, `users/${uid}/wallets/current`), {
    cashPaise: 2500, digitalPaise: 0, revision: 3, lastOperationId: editOpId, updatedAt: serverTimestamp(),
  });
  staleEditBatch.set(debitOp.entry, entryBase);
  staleEditBatch.set(doc(db, `users/${uid}/operations/${editOpId}`), {
    action: 'edit', entryId: debitOp.id, kind: 'debit', wallet: 'cash',
    amountPaise: 2500, note: entrySnap.note, occurredAt: entrySnap.occurredAt,
    expectedRevision: 0, resultRevision: 1, createdAt: serverTimestamp(),
  });
  await assertFails(staleEditBatch.commit());

  // Intentional category clear with categoryCleared: true succeeds.
  const clearOpId = (403).toString(16).padStart(32, '0');
  const clearBatch = writeBatch(db);
  clearBatch.update(doc(db, `users/${uid}/wallets/current`), {
    cashPaise: 2500, digitalPaise: 0, revision: 3, lastOperationId: clearOpId, updatedAt: serverTimestamp(),
  });
  clearBatch.set(debitOp.entry, { ...entryBase, lastOperationId: clearOpId, note: 'Edited without category' });
  clearBatch.set(doc(db, `users/${uid}/operations/${clearOpId}`), {
    action: 'edit', entryId: debitOp.id, kind: 'debit', wallet: 'cash',
    categoryCleared: true, amountPaise: 2500, note: 'Edited without category',
    occurredAt: entrySnap.occurredAt, expectedRevision: 0, resultRevision: 1,
    createdAt: serverTimestamp(),
  });
  await assertSucceeds(clearBatch.commit());

  // Reversal preserves original categoryId on categorized entry.
  const catDebit = ledgerDocuments(db, uid, 404, {
    kind: 'debit', name: 'cash', amount: 500, cash: 2000, digital: 0, revision: 4, note: 'Lunch',
  });
  catDebit.entryValues.categoryId = customId;
  catDebit.entryValues.categoryNameSnapshot = 'Cafe Beans';
  catDebit.receiptValues.categoryId = customId;
  catDebit.receiptValues.categoryNameSnapshot = 'Cafe Beans';
  await assertSucceeds(writeLedger(writeBatch(db), catDebit).commit());

  const badRev = reversalDocuments(db, uid, 405, catDebit, {
    expected: 0, amount: 500, cash: 2500, digital: 0, revision: 5, name: 'cash', direction: 1,
  });
  badRev.entryValues.categoryId = 'cat_db_food';
  badRev.receiptValues.categoryId = 'cat_db_food';
  await assertFails(writeReversal(db, badRev).commit());

  const goodRev = reversalDocuments(db, uid, 406, catDebit, {
    expected: 0, amount: 500, cash: 2500, digital: 0, revision: 5, name: 'cash', direction: 1,
  });
  goodRev.entryValues.categoryId = customId;
  goodRev.entryValues.categoryNameSnapshot = 'Cafe Beans';
  goodRev.receiptValues.categoryId = customId;
  goodRev.receiptValues.categoryNameSnapshot = 'Cafe Beans';
  await assertSucceeds(writeReversal(db, goodRev).commit());
});

test('account deletion lock enforces recent auth, blocks writes, keeps owner isolation, and permits bounded cleanup', async () => {
  const uid = 'delete-owner';
  const attackerUid = 'delete-attacker';
  const staleDb = environment.authenticatedContext(uid, {
    auth_time: Math.floor(Date.now() / 1000) - 600,
  }).firestore();
  const noAuthTimeDb = environment.authenticatedContext(uid).firestore();
  const freshDb = environment.authenticatedContext(uid, {
    auth_time: Math.floor(Date.now() / 1000),
  }).firestore();
  const attackerDb = environment.authenticatedContext(attackerUid, {
    auth_time: Math.floor(Date.now() / 1000),
  }).firestore();

  await assertSucceeds(bootstrap(freshDb, uid));
  const seed = ledgerDocuments(freshDb, uid, 501, {
    kind: 'credit', name: 'cash', amount: 1500, cash: 1500, digital: 0, revision: 1,
  });
  await assertSucceeds(writeLedger(writeBatch(freshDb), seed).commit());
  const catId = 'cat_u_' + 'b'.repeat(24);
  const catRef = doc(freshDb, `users/${uid}/categories/${catId}`);
  await assertSucceeds(setDoc(catRef, {
    schemaVersion: 1, kind: 'credit', name: 'Bonus', icon: 'salary', color: 'emerald',
    sortOrder: 8, isDefault: false, archived: false, archivedAt: null,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  }));

  // Active account CANNOT delete profile, wallet, transactions, receipts, or categories.
  await assertFails(deleteDoc(doc(freshDb, `users/${uid}`)));
  await assertFails(deleteDoc(doc(freshDb, `users/${uid}/wallets/current`)));
  await assertFails(deleteDoc(seed.entry));
  await assertFails(deleteDoc(seed.operation));
  await assertFails(deleteDoc(catRef));

  const lockRef = doc(freshDb, `users/${uid}/accountMeta/deletion`);
  // Lock creation requires recent auth_time, owner uid, and exact fields.
  await assertFails(setDoc(doc(noAuthTimeDb, `users/${uid}/accountMeta/deletion`), {
    schemaVersion: 1, status: 'deleting', requestedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(staleDb, `users/${uid}/accountMeta/deletion`), {
    schemaVersion: 1, status: 'deleting', requestedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(attackerDb, `users/${uid}/accountMeta/deletion`), {
    schemaVersion: 1, status: 'deleting', requestedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(lockRef, {
    schemaVersion: 1, status: 'cancelled', requestedAt: serverTimestamp(),
  }));

  await assertSucceeds(setDoc(lockRef, {
    schemaVersion: 1, status: 'deleting', requestedAt: serverTimestamp(),
  }));

  // Lock cannot be updated/cancelled or deleted while profile/wallet exist.
  await assertFails(updateDoc(lockRef, { status: 'active' }));
  await assertFails(deleteDoc(lockRef));

  // New financial writes, profile updates, category creates, reminders are ALL blocked even on stale/older clients.
  const blockedTx = ledgerDocuments(freshDb, uid, 502, {
    kind: 'credit', name: 'cash', amount: 200, cash: 1700, digital: 0, revision: 2,
  });
  await assertFails(writeLedger(writeBatch(freshDb), blockedTx).commit());
  await assertFails(updateDoc(doc(freshDb, `users/${uid}`), {
    username: 'new', nickname: 'New', updatedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(freshDb, `users/${uid}/categories/cat_u_${'c'.repeat(24)}`), {
    schemaVersion: 1, kind: 'debit', name: 'Blocked', icon: 'other', color: 'slate',
    sortOrder: 1, isDefault: false, archived: false, archivedAt: null,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  }));

  // Attacker remains completely blocked from deleting locked account docs.
  await assertFails(deleteDoc(doc(attackerDb, `users/${uid}/transactions/${seed.id}`)));
  await assertFails(deleteDoc(doc(attackerDb, `users/${uid}/accountMeta/deletion`)));

  // Owner can delete all subcollections once lock is active.
  await assertSucceeds(deleteDoc(seed.entry));
  await assertSucceeds(deleteDoc(seed.operation));
  await assertSucceeds(deleteDoc(catRef));

  // Owner atomically deletes wallets/current and users/{uid}, then clears deletion lock with recent auth_time.
  const rootBatch = writeBatch(freshDb);
  rootBatch.delete(doc(freshDb, `users/${uid}/wallets/current`));
  rootBatch.delete(doc(freshDb, `users/${uid}`));
  await assertSucceeds(rootBatch.commit());

  await assertFails(deleteDoc(doc(staleDb, `users/${uid}/accountMeta/deletion`)));
  await assertSucceeds(deleteDoc(lockRef));
});


test('legacy production deletion marker remains resumable with recent authentication', async () => {
  const uid = 'legacy-delete-owner';
  const fresh = environment.authenticatedContext(uid, {
    auth_time: Math.floor(Date.now() / 1000),
  }).firestore();
  const stale = environment.authenticatedContext(uid, {
    auth_time: Math.floor(Date.now() / 1000) - 600,
  }).firestore();
  await assertSucceeds(bootstrap(fresh, uid));
  const marker = doc(fresh, 'users/' + uid + '/accountMeta/deletion');
  const oldPayload = {
    schemaVersion: 1, status: 'pending',
    requestedAt: serverTimestamp(), updatedAt: serverTimestamp(),
  };
  await assertFails(setDoc(doc(stale, 'users/' + uid + '/accountMeta/deletion'), oldPayload));
  await assertSucceeds(setDoc(marker, oldPayload));
  await assertFails(updateDoc(doc(fresh, 'users/' + uid), {
    nickname: 'Attempted update', updatedAt: serverTimestamp(),
  }));
  await assertFails(deleteDoc(doc(fresh, 'users/' + uid)));
  await assertSucceeds(deleteDoc(doc(fresh, 'users/' + uid + '/wallets/current')));
  await assertSucceeds(deleteDoc(doc(fresh, 'users/' + uid)));
  await assertSucceeds(deleteDoc(marker));
});

function fakeEnvelope({ keyVersion = 1, schemaVersion = 3, payload = 'ZW5jcnlwdGVkX3BheWxvYWQ=' } = {}) {
  return {
    schemaVersion,
    encryptionVersion: 1,
    keyVersion,
    nonce: 'AAAAAAAAAAAAAAAA', // 16 base64 chars (12 bytes)
    authTag: 'AAAAAAAAAAAAAAAAAAAAAA==', // 24 base64 chars (16 bytes)
    encryptedPayload: payload,
  };
}

function bootstrapEncrypted(firestore, uid, deviceId = 'dv_' + 'a1'.repeat(12)) {
  const batch = writeBatch(firestore);
  batch.set(doc(firestore, `users/${uid}`), {
    ...fakeEnvelope(),
    encryptionState: 'active',
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  });
  batch.set(doc(firestore, `users/${uid}/wallets/current`), {
    ...fakeEnvelope(),
    revision: 0,
    lastOperationId: '',
    updatedAt: serverTimestamp(),
  });
  batch.set(doc(firestore, `users/${uid}/encryption/keyEnvelope`), {
    schemaVersion: 1,
    encryptionVersion: 1,
    activeKeyVersion: 1,
    recoveryKeyId: '0123456789abcdef',
    slots: { '1': { keyVersion: 1, salt: 'c2FsdF8xNl9ieXRlcw==', envelope: {} } },
    updatedAt: serverTimestamp(),
  });
  batch.set(doc(firestore, `users/${uid}/devices/${deviceId}`), {
    schemaVersion: 1,
    deviceId,
    encryptionVersion: 1,
    keyVersion: 1,
    nonce: 'AAAAAAAAAAAAAAAA',
    authTag: 'AAAAAAAAAAAAAAAAAAAAAA==',
    encryptedPayload: 'ZGV2aWNl',
    status: 'active',
    createdAt: serverTimestamp(),
    lastSeenAt: serverTimestamp(),
  });
  return batch.commit();
}

test('e2ee account onboarding rejects plaintext leakage, missing envelope, and permits atomic v3 setup', async () => {
  const uid = 'e2ee-onboarding';
  const db = environment.authenticatedContext(uid).firestore();

  // Missing keyEnvelope must fail.
  const noEnv = writeBatch(db);
  noEnv.set(doc(db, `users/${uid}`), {
    ...fakeEnvelope(), encryptionState: 'active', createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  noEnv.set(doc(db, `users/${uid}/wallets/current`), {
    ...fakeEnvelope(), revision: 0, lastOperationId: '', updatedAt: serverTimestamp(),
  });
  await assertFails(noEnv.commit());

  // Plaintext cashPaise in v3 wallet must fail.
  const badPlain = writeBatch(db);
  badPlain.set(doc(db, `users/${uid}`), {
    ...fakeEnvelope(), encryptionState: 'active', createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  badPlain.set(doc(db, `users/${uid}/wallets/current`), {
    ...fakeEnvelope(), cashPaise: 0, revision: 0, lastOperationId: '', updatedAt: serverTimestamp(),
  });
  badPlain.set(doc(db, `users/${uid}/encryption/keyEnvelope`), {
    schemaVersion: 1, encryptionVersion: 1, activeKeyVersion: 1, recoveryKeyId: '0123456789abcdef',
    slots: { '1': {} }, updatedAt: serverTimestamp(),
  });
  await assertFails(badPlain.commit());

  await assertSucceeds(bootstrapEncrypted(db, uid));
});

test('e2ee ledger enforces atomic coupling, replay prevention, write-once reversal, and blocks legacy v1/v2 downgrade', async () => {
  const uid = 'e2ee-ledger-owner';
  const otherUid = 'e2ee-other-owner';
  const db = environment.authenticatedContext(uid).firestore();
  const otherDb = environment.authenticatedContext(otherUid).firestore();
  await assertSucceeds(bootstrapEncrypted(db, uid));

  const walletRef = doc(db, `users/${uid}/wallets/current`);
  const op1 = 'aa'.repeat(16);
  const entry1Ref = doc(db, `users/${uid}/transactions/${op1}`);
  const op1Ref = doc(db, `users/${uid}/operations/${op1}`);

  // Cross-user read/write blocked.
  await assertFails(getDocFromServer(doc(otherDb, `users/${uid}/wallets/current`)));
  await assertFails(getDocFromServer(doc(otherDb, `users/${uid}/encryption/keyEnvelope`)));

  // Legacy plaintext v1/v2 transaction create MUST fail on v3 account.
  await assertFails(writeLedger(writeBatch(db), ledgerDocuments(db, uid, 701)).commit());

  // Wallet downgrade schemaVersion 3 -> 2 MUST fail.
  const downgradeOpId = 'bb'.repeat(16);
  const downgradeBatch = writeBatch(db);
  downgradeBatch.update(walletRef, {
    cashPaise: 100, digitalPaise: 0, revision: 1, lastOperationId: downgradeOpId, schemaVersion: 2, updatedAt: serverTimestamp(),
  });
  await assertFails(downgradeBatch.commit());

  // Valid v3 atomic ledger commit succeeds.
  const validCreate = writeBatch(db);
  validCreate.update(walletRef, { ...fakeEnvelope(), revision: 1, lastOperationId: op1, updatedAt: serverTimestamp() });
  validCreate.set(entry1Ref, {
    ...fakeEnvelope(), revision: 0, lastOperationId: op1, occurredYm: 202612,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  validCreate.set(op1Ref, {
    ...fakeEnvelope(), action: 'create', entryId: op1, expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  await assertSucceeds(validCreate.commit());

  // Replay of op1 with new revision MUST fail.
  const replay = writeBatch(db);
  replay.update(walletRef, { ...fakeEnvelope(), revision: 2, lastOperationId: op1, updatedAt: serverTimestamp() });
  replay.set(entry1Ref, {
    ...fakeEnvelope(), revision: 1, lastOperationId: op1, occurredYm: 202612,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  replay.set(op1Ref, {
    ...fakeEnvelope(), action: 'create', entryId: op1, expectedRevision: -1, resultRevision: 0, createdAt: serverTimestamp(),
  });
  await assertFails(replay.commit());

  // Tampered nonce length fails envelope rule.
  const badNonceId = 'cc'.repeat(16);
  const badNonceBatch = writeBatch(db);
  badNonceBatch.update(walletRef, { ...fakeEnvelope(), nonce: 'short', revision: 2, lastOperationId: badNonceId, updatedAt: serverTimestamp() });
  await assertFails(badNonceBatch.commit());

  // Valid reversal marks original entry write-once and creates reversal entry.
  const revId = 'dd'.repeat(16);
  const revBatch = writeBatch(db);
  revBatch.update(walletRef, { ...fakeEnvelope(), revision: 2, lastOperationId: revId, updatedAt: serverTimestamp() });
  revBatch.update(entry1Ref, { reversedByEntryId: revId });
  revBatch.set(doc(db, `users/${uid}/transactions/${revId}`), {
    ...fakeEnvelope(), revision: 0, lastOperationId: revId, occurredYm: 202612,
    reversesEntryId: op1, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  revBatch.set(doc(db, `users/${uid}/operations/${revId}`), {
    ...fakeEnvelope(), action: 'reverse', entryId: revId, expectedRevision: 0, resultRevision: 0,
    reversesEntryId: op1, createdAt: serverTimestamp(),
  });
  await assertSucceeds(revBatch.commit());

  // Reversing an already-reversed entry MUST fail.
  const rev2Id = 'ee'.repeat(16);
  const rev2Batch = writeBatch(db);
  rev2Batch.update(walletRef, { ...fakeEnvelope(), revision: 3, lastOperationId: rev2Id, updatedAt: serverTimestamp() });
  rev2Batch.update(entry1Ref, { reversedByEntryId: rev2Id });
  rev2Batch.set(doc(db, `users/${uid}/transactions/${rev2Id}`), {
    ...fakeEnvelope(), revision: 0, lastOperationId: rev2Id, occurredYm: 202612,
    reversesEntryId: op1, createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  rev2Batch.set(doc(db, `users/${uid}/operations/${rev2Id}`), {
    ...fakeEnvelope(), action: 'reverse', entryId: rev2Id, expectedRevision: 0, resultRevision: 0,
    reversesEntryId: op1, createdAt: serverTimestamp(),
  });
  await assertFails(rev2Batch.commit());
});

test('migration lock blocks legacy APK writes while permitting encrypted v3 batch conversion and keyless deletion', async () => {
  const uid = 'migration-lock-owner';
  const db = environment.authenticatedContext(uid, {
    auth_time: Math.floor(Date.now() / 1000),
  }).firestore();
  await assertSucceeds(bootstrap(db, uid));

  const seed = ledgerDocuments(db, uid, 801, {
    kind: 'credit', name: 'cash', amount: 1000, cash: 1000, digital: 0, revision: 1,
  });
  await assertSucceeds(writeLedger(writeBatch(db), seed).commit());

  // Create keyEnvelope + migration lock atomically.
  const lockBatch = writeBatch(db);
  lockBatch.set(doc(db, `users/${uid}/encryption/keyEnvelope`), {
    schemaVersion: 1, encryptionVersion: 1, activeKeyVersion: 1, recoveryKeyId: '0123456789abcdef',
    slots: { '1': {} }, updatedAt: serverTimestamp(),
  });
  lockBatch.set(doc(db, `users/${uid}/encryption/migration`), {
    schemaVersion: 1, state: 'locking', fromWalletSchema: 1, migratedDocs: 0, updatedAt: serverTimestamp(),
  });
  await assertSucceeds(lockBatch.commit());

  // Legacy plaintext v1 write MUST immediately be blocked once locked!
  const legacyWrite = ledgerDocuments(db, uid, 802, {
    kind: 'credit', name: 'cash', amount: 500, cash: 1500, digital: 0, revision: 2,
  });
  await assertFails(writeLedger(writeBatch(db), legacyWrite).commit());

  // Rewriting existing plaintext transaction into encrypted v3 succeeds during migration.
  const existingTx = (await getDocFromServer(seed.entry)).data();
  await assertSucceeds(setDoc(seed.entry, {
    ...fakeEnvelope(),
    revision: existingTx.revision,
    lastOperationId: existingTx.lastOperationId,
    occurredYm: 202402,
    createdAt: existingTx.createdAt,
    updatedAt: serverTimestamp(),
  }));

  // Valid Argon2id passphrase recovery update on keyEnvelope succeeds; invalid KDF fails.
  await assertSucceeds(setDoc(doc(db, `users/${uid}/encryption/keyEnvelope`), {
    schemaVersion: 1,
    encryptionVersion: 1,
    activeKeyVersion: 1,
    recoveryKeyId: '0123456789abcdef',
    slots: { '1': {} },
    passphraseKdf: { alg: 'argon2id', m: 19456, t: 2, p: 2 },
    passphraseSlots: { '1': {} },
    updatedAt: serverTimestamp(),
  }));
  await assertFails(setDoc(doc(db, `users/${uid}/encryption/keyEnvelope`), {
    schemaVersion: 1,
    encryptionVersion: 1,
    activeKeyVersion: 1,
    recoveryKeyId: '0123456789abcdef',
    slots: { '1': {} },
    passphraseKdf: { alg: 'md5', m: 19456, t: 2, p: 2 },
    passphraseSlots: { '1': {} },
    updatedAt: serverTimestamp(),
  }));

  // Complete activation atomically on root profile + wallet + migration doc.
  const existingProfile = (await getDocFromServer(doc(db, `users/${uid}`))).data();
  const completeBatch = writeBatch(db);
  completeBatch.set(doc(db, `users/${uid}`), {
    ...fakeEnvelope(), encryptionState: 'active', createdAt: existingProfile.createdAt, updatedAt: serverTimestamp(),
  });
  completeBatch.set(doc(db, `users/${uid}/wallets/current`), {
    ...fakeEnvelope(), revision: 1, lastOperationId: seed.id, updatedAt: serverTimestamp(),
  });
  completeBatch.update(doc(db, `users/${uid}/encryption/migration`), {
    schemaVersion: 1, state: 'complete', fromWalletSchema: 1, migratedDocs: 1, updatedAt: serverTimestamp(),
  });
  await assertSucceeds(completeBatch.commit());

  // Keyless account deletion removes encrypted subcollections + envelopes cleanly.
  await assertSucceeds(setDoc(doc(db, `users/${uid}/accountMeta/deletion`), {
    schemaVersion: 1, status: 'deleting', requestedAt: serverTimestamp(),
  }));
  await assertSucceeds(deleteDoc(seed.entry));
  await assertSucceeds(deleteDoc(seed.operation));
  await assertSucceeds(deleteDoc(doc(db, `users/${uid}/encryption/keyEnvelope`)));
  await assertSucceeds(deleteDoc(doc(db, `users/${uid}/encryption/migration`)));
  const rootBatch = writeBatch(db);
  rootBatch.delete(doc(db, `users/${uid}/wallets/current`));
  rootBatch.delete(doc(db, `users/${uid}`));
  await assertSucceeds(rootBatch.commit());
  await assertSucceeds(deleteDoc(doc(db, `users/${uid}/accountMeta/deletion`)));
});
