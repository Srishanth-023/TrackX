import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/app_reliability.dart';
import '../features/ledger/ledger.dart';

abstract interface class PendingLedgerStore {
  Future<String?> read();
  Future<void> write(String payload);
  Future<void> clear(String payload);
}

class AndroidPendingLedgerStore implements PendingLedgerStore {
  const AndroidPendingLedgerStore(this.projectId, this.uid);

  static const _channel = MethodChannel('trackx/pending-ledger');
  final String projectId;
  final String uid;

  Map<String, String> get _scope => {'projectId': projectId, 'uid': uid};

  @override
  Future<String?> read() => _channel.invokeMethod<String>('read', _scope);

  @override
  Future<void> write(String payload) =>
      _channel.invokeMethod<void>('write', {..._scope, 'payload': payload});

  @override
  Future<void> clear(String payload) =>
      _channel.invokeMethod<void>('clear', {..._scope, 'payload': payload});
}

class RecoverableLedger implements LedgerRepository {
  RecoverableLedger(this._ledger, this._store);

  final LedgerRepository _ledger;
  final PendingLedgerStore _store;
  bool _submitting = false;

  Future<LedgerIntent?> loadPending() async {
    final payload = await _store.read();
    if (payload == null) return null;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid recovery record.');
      }
      final intent = LedgerIntent.fromRecoveryJson(decoded);
      intent.validate();
      return intent;
    } on Exception catch (error, stack) {
      TrackXDiagnostics.instance.recordError(
        error,
        stack,
        operation: 'ledger.loadPending',
      );
      throw const LedgerFailure(
        'TrackX found an unreadable pending transaction record.',
        uncertain: true,
      );
    }
  }

  String _encode(LedgerIntent intent) => jsonEncode(intent.toRecoveryJson());

  @override
  Future<void> commit(LedgerIntent intent) async {
    if (_submitting) {
      throw const LedgerFailure('Another transaction is already in progress.');
    }
    _submitting = true;
    try {
      final payload = _encode(intent);
      final pending = await _readForSubmit();
      if (pending != null && pending != payload) {
        throw const LedgerFailure('Confirm the pending transaction first.');
      }
      if (pending == null) {
        intent.validate();
        try {
          await _store.write(payload);
        } on Exception {
          throw const LedgerFailure(
            'TrackX couldn’t save the retry record. Retry to check its status.',
            uncertain: true,
          );
        }
      }
      try {
        TrackXDiagnostics.instance.breadcrumb(
          'ledger.commit.${intent.kind.name}',
        );
        await _ledger.commit(intent);
      } on LedgerFailure catch (error) {
        if (!error.uncertain) {
          await _clear(payload);
        } else {
          TrackXDiagnostics.instance.breadcrumb('ledger.uncertain');
        }
        rethrow;
      }
      await _clear(payload);
      TrackXDiagnostics.instance.breadcrumb('ledger.confirmed');
    } finally {
      _submitting = false;
    }
  }

  Future<String?> _readForSubmit() async {
    try {
      return await _store.read();
    } on Exception {
      throw const LedgerFailure(
        'TrackX couldn’t read the retry record. Retry to check its status.',
        uncertain: true,
      );
    }
  }

  Future<void> _clear(String payload) async {
    try {
      await _store.clear(payload);
    } on Exception {
      throw const LedgerFailure(
        'TrackX couldn’t clear the retry record. Retry to check its status.',
        uncertain: true,
      );
    }
  }

  @override
  Future<LedgerPage> fetchPage({
    DateTime? start,
    DateTime? end,
    LedgerCursor? after,
    int limit = 100,
  }) => _ledger.fetchPage(start: start, end: end, after: after, limit: limit);
}
