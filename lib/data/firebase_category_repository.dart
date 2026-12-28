import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/e2ee/e2ee_crypto.dart';
import '../core/e2ee/e2ee_document_codec.dart';
import '../core/e2ee/e2ee_session.dart';
import '../core/firestore_requests.dart';
import '../features/categories/categories.dart';

class FirebaseCategoryRepository implements CategoryRepository {
  FirebaseCategoryRepository(
    FirebaseFirestore firestore,
    String uid, {
    this.e2ee,
    E2eeDocumentCodec? codec,
  }) : _user = firestore.collection('users').doc(uid),
       _requests = FirestoreRequests.forDatabase(firestore),
       _codec = codec ?? E2eeDocumentCodec();

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;
  final E2eeSessionController? e2ee;
  final E2eeDocumentCodec _codec;

  static const GetOptions _server = GetOptions(source: Source.server);

  CollectionReference<Map<String, dynamic>> get _categories =>
      _user.collection('categories');

  E2eeKeyring _requireKeyring() {
    final keyring = e2ee?.keyring;
    if (keyring == null || keyring.isDisposed || keyring.uid != _user.id) {
      throw const E2eeFailure(
        E2eeFailureCode.missingKey,
        'Unlock encryption keys to access categories.',
      );
    }
    return keyring;
  }

  Future<bool> _isEncryptedAccount() async {
    final walletSnap = await _requests.read(
      () => _user.collection('wallets').doc('current').get(_server),
    );
    return walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;
  }

  Future<
    ({
      List<TransactionCategory> merged,
      Set<String> persistedIds,
      bool encryptedAccount,
    })
  >
  _loadServer() async {
    final results = await _requests.read(
      () => Future.wait([
        _categories.limit(100).get(_server),
        _user.collection('wallets').doc('current').get(_server),
      ]),
    );
    final snap = results[0] as QuerySnapshot<Map<String, dynamic>>;
    final walletSnap = results[1] as DocumentSnapshot<Map<String, dynamic>>;
    final isEncrypted =
        walletSnap.data()?['schemaVersion'] == e2eeSchemaVersion;

    final stored = <TransactionCategory>[];
    final persisted = <String>{};
    for (final doc in snap.docs) {
      final parsed = await _decodeDoc(doc);
      if (parsed != null) {
        stored.add(parsed);
        persisted.add(doc.id);
      }
    }
    return (
      merged: DefaultCategoryCatalog.mergeWithOverrides(stored),
      persistedIds: persisted,
      encryptedAccount: isEncrypted,
    );
  }

  Future<TransactionCategory?> _decodeDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final raw = doc.data();
    if (raw == null || !isValidCategoryId(doc.id)) return null;
    final schemaVersion = raw['schemaVersion'];
    if (schemaVersion == e2eeSchemaVersion) {
      final keyring = _requireKeyring();
      final data = await _codec.decryptDocument(
        keyring: keyring,
        domain: E2eeDomain.categories,
        recordType: E2eeRecordType.category,
        docId: doc.id,
        data: raw,
        binding: 'category',
      );
      final kind = CategoryKind.fromStorage(data['kind']);
      final name = data['name'];
      if (kind == null || name is! String || name.trim().isEmpty) {
        return null;
      }
      return TransactionCategory(
        id: doc.id,
        kind: kind,
        name: name,
        icon: CategoryIcon.fromStorage(data['icon']),
        color: CategoryColor.fromStorage(data['color']),
        sortOrder: (data['sortOrder'] as num?)?.toInt() ?? 0,
        isDefault: data['isDefault'] as bool? ?? false,
        archived: data['archived'] as bool? ?? false,
        createdAt: _millisOrStamp(data['createdAtMs'], raw['createdAt']),
        updatedAt: _millisOrStamp(data['updatedAtMs'], raw['updatedAt']),
        archivedAt: _millisOrStamp(data['archivedAtMs'], null),
      );
    }

    final kind = CategoryKind.fromStorage(raw['kind']);
    final name = raw['name'];
    if (schemaVersion is! int ||
        schemaVersion != 1 ||
        kind == null ||
        name is! String ||
        name.trim().isEmpty) {
      return null;
    }
    final createdAt = raw['createdAt'];
    final updatedAt = raw['updatedAt'];
    final archivedAt = raw['archivedAt'];
    return TransactionCategory(
      id: doc.id,
      kind: kind,
      name: name,
      icon: CategoryIcon.fromStorage(raw['icon']),
      color: CategoryColor.fromStorage(raw['color']),
      sortOrder: (raw['sortOrder'] as num?)?.toInt() ?? 0,
      isDefault: raw['isDefault'] as bool? ?? false,
      archived: raw['archived'] as bool? ?? false,
      createdAt: createdAt is Timestamp ? createdAt.toDate().toUtc() : null,
      updatedAt: updatedAt is Timestamp ? updatedAt.toDate().toUtc() : null,
      archivedAt: archivedAt is Timestamp ? archivedAt.toDate().toUtc() : null,
    );
  }

  DateTime? _millisOrStamp(Object? millis, Object? stamp) {
    if (millis is int) {
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    }
    return stamp is Timestamp ? stamp.toDate().toUtc() : null;
  }

  Future<Map<String, Object?>> _encodeEncryptedCategory({
    required String id,
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
    required int sortOrder,
    required bool isDefault,
    required bool archived,
    DateTime? archivedAt,
    DateTime? createdAt,
  }) async {
    final keyring = _requireKeyring();
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final sealed = await _codec.encryptDocument(
      keyring: keyring,
      domain: E2eeDomain.categories,
      recordType: E2eeRecordType.category,
      docId: id,
      payload: {
        'kind': kind.name,
        'name': name,
        'icon': icon.name,
        'color': color.name,
        'sortOrder': sortOrder.clamp(0, 100),
        'isDefault': isDefault,
        'archived': archived,
        if (archived)
          'archivedAtMs':
              (archivedAt ?? DateTime.now().toUtc()).millisecondsSinceEpoch,
        'createdAtMs': createdAt?.millisecondsSinceEpoch ?? nowMs,
        'updatedAtMs': nowMs,
      },
      binding: 'category',
    );
    return sealed;
  }

  @override
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  }) async {
    try {
      final loaded = await _loadServer();
      return loaded.merged
          .where(
            (c) =>
                (kind == null || c.kind == kind) &&
                (includeArchived || !c.archived),
          )
          .toList(growable: false);
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    } on E2eeFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }

  @override
  Future<TransactionCategory> createCategory({
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async {
    try {
      final loaded = await _loadServer();
      final kindItems = loaded.merged.where((c) => c.kind == kind).toList();
      if (kindItems.length >= maxCategoriesPerKind) {
        throw CategoryFailure(
          'You can keep up to $maxCategoriesPerKind ${kind.label.toLowerCase()} categories.',
        );
      }
      final error = validateCategoryName(
        name,
        kind: kind,
        existing: loaded.merged,
      );
      if (error != null) throw CategoryFailure(error);

      final active = kindItems.where((c) => !c.archived);
      final nextOrder = active.isEmpty
          ? 0
          : (active.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b) + 1)
                .clamp(0, 100);
      final id = newCustomCategoryId();
      final trimmed = name.trim();
      final audit = FieldValue.serverTimestamp();
      final now = DateTime.now().toUtc();

      if (loaded.encryptedAccount) {
        final sealed = await _encodeEncryptedCategory(
          id: id,
          kind: kind,
          name: trimmed,
          icon: icon,
          color: color,
          sortOrder: nextOrder,
          isDefault: false,
          archived: false,
          createdAt: now,
        );
        await _requests.run(
          () => _categories.doc(id).set({
            ...sealed,
            'createdAt': audit,
            'updatedAt': audit,
          }),
        );
      } else {
        await _requests.run(
          () => _categories.doc(id).set({
            'schemaVersion': 1,
            'kind': kind.name,
            'name': trimmed,
            'icon': icon.name,
            'color': color.name,
            'sortOrder': nextOrder,
            'isDefault': false,
            'archived': false,
            'createdAt': audit,
            'updatedAt': audit,
          }),
        );
      }
      return TransactionCategory(
        id: id,
        kind: kind,
        name: trimmed,
        icon: icon,
        color: color,
        sortOrder: nextOrder,
        isDefault: false,
        archived: false,
        createdAt: now,
        updatedAt: now,
      );
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    } on E2eeFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }

  @override
  Future<TransactionCategory> updateCategory({
    required String id,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  }) async {
    try {
      final loaded = await _loadServer();
      final target = loaded.merged.where((c) => c.id == id).firstOrNull;
      if (target == null) {
        throw const CategoryFailure('Category could not be found.');
      }
      final error = validateCategoryName(
        name,
        kind: target.kind,
        existing: loaded.merged,
        excludeId: id,
      );
      if (error != null) throw CategoryFailure(error);

      final trimmed = name.trim();
      final audit = FieldValue.serverTimestamp();
      final ref = _categories.doc(id);
      if (loaded.encryptedAccount || await _isEncryptedAccount()) {
        final sealed = await _encodeEncryptedCategory(
          id: id,
          kind: target.kind,
          name: trimmed,
          icon: icon,
          color: color,
          sortOrder: target.sortOrder,
          isDefault: target.isDefault,
          archived: target.archived,
          archivedAt: target.archivedAt,
          createdAt: target.createdAt,
        );
        if (loaded.persistedIds.contains(id)) {
          await _requests.run(
            () => ref.update({...sealed, 'updatedAt': audit}),
          );
        } else {
          await _requests.run(
            () => ref.set({...sealed, 'createdAt': audit, 'updatedAt': audit}),
          );
        }
      } else if (loaded.persistedIds.contains(id)) {
        await _requests.run(
          () => ref.update({
            'name': trimmed,
            'icon': icon.name,
            'color': color.name,
            'updatedAt': audit,
          }),
        );
      } else {
        await _requests.run(
          () => ref.set({
            'schemaVersion': 1,
            'kind': target.kind.name,
            'name': trimmed,
            'icon': icon.name,
            'color': color.name,
            'sortOrder': target.sortOrder.clamp(0, 100),
            'isDefault': target.isDefault,
            'archived': target.archived,
            if (target.archived) 'archivedAt': audit,
            'createdAt': audit,
            'updatedAt': audit,
          }),
        );
      }
      return target.copyWith(
        name: trimmed,
        icon: icon,
        color: color,
        updatedAt: DateTime.now().toUtc(),
      );
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    } on E2eeFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }

  @override
  Future<void> reorderCategories(
    CategoryKind kind,
    List<String> orderedIds,
  ) async {
    try {
      final loaded = await _loadServer();
      final activeMap = {
        for (final c in loaded.merged)
          if (c.kind == kind && !c.archived) c.id: c,
      };
      if (orderedIds.length != activeMap.length ||
          orderedIds.toSet().length != orderedIds.length ||
          !orderedIds.every(activeMap.containsKey)) {
        throw const CategoryFailure(
          'Refresh categories and try reordering again.',
        );
      }
      final batch = _user.firestore.batch();
      final audit = FieldValue.serverTimestamp();
      var touched = 0;
      for (var index = 0; index < orderedIds.length; index++) {
        final id = orderedIds[index];
        final current = activeMap[id]!;
        if (current.sortOrder == index && loaded.persistedIds.contains(id)) {
          continue;
        }
        final ref = _categories.doc(id);
        if (loaded.encryptedAccount) {
          final sealed = await _encodeEncryptedCategory(
            id: id,
            kind: current.kind,
            name: current.name,
            icon: current.icon,
            color: current.color,
            sortOrder: index,
            isDefault: current.isDefault,
            archived: false,
            createdAt: current.createdAt,
          );
          if (loaded.persistedIds.contains(id)) {
            batch.update(ref, {...sealed, 'updatedAt': audit});
          } else {
            batch.set(ref, {...sealed, 'createdAt': audit, 'updatedAt': audit});
          }
        } else if (loaded.persistedIds.contains(id)) {
          batch.update(ref, {'sortOrder': index, 'updatedAt': audit});
        } else {
          batch.set(ref, {
            'schemaVersion': 1,
            'kind': current.kind.name,
            'name': current.name,
            'icon': current.icon.name,
            'color': current.color.name,
            'sortOrder': index,
            'isDefault': current.isDefault,
            'archived': false,
            'createdAt': audit,
            'updatedAt': audit,
          });
        }
        touched++;
      }
      if (touched > 0) {
        await _requests.run(() => batch.commit());
      }
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    } on E2eeFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }

  @override
  Future<TransactionCategory> archiveCategory(String id) =>
      _setArchived(id, true);

  @override
  Future<TransactionCategory> restoreCategory(String id) =>
      _setArchived(id, false);

  Future<TransactionCategory> _setArchived(String id, bool archived) async {
    try {
      final loaded = await _loadServer();
      final target = loaded.merged.where((c) => c.id == id).firstOrNull;
      if (target == null) {
        throw const CategoryFailure('Category could not be found.');
      }
      if (target.archived == archived) return target;
      final audit = FieldValue.serverTimestamp();
      final now = DateTime.now().toUtc();
      final ref = _categories.doc(id);
      if (loaded.encryptedAccount) {
        final sealed = await _encodeEncryptedCategory(
          id: id,
          kind: target.kind,
          name: target.name,
          icon: target.icon,
          color: target.color,
          sortOrder: target.sortOrder,
          isDefault: target.isDefault,
          archived: archived,
          archivedAt: archived ? now : null,
          createdAt: target.createdAt,
        );
        if (loaded.persistedIds.contains(id)) {
          await _requests.run(
            () => ref.update({...sealed, 'updatedAt': audit}),
          );
        } else {
          await _requests.run(
            () => ref.set({...sealed, 'createdAt': audit, 'updatedAt': audit}),
          );
        }
      } else if (loaded.persistedIds.contains(id)) {
        await _requests.run(
          () => ref.update({
            'archived': archived,
            'archivedAt': archived ? audit : FieldValue.delete(),
            'updatedAt': audit,
          }),
        );
      } else {
        await _requests.run(
          () => ref.set({
            'schemaVersion': 1,
            'kind': target.kind.name,
            'name': target.name,
            'icon': target.icon.name,
            'color': target.color.name,
            'sortOrder': target.sortOrder.clamp(0, 100),
            'isDefault': target.isDefault,
            'archived': archived,
            if (archived) 'archivedAt': audit,
            'createdAt': audit,
            'updatedAt': audit,
          }),
        );
      }
      return target.copyWith(
        archived: archived,
        updatedAt: now,
        archivedAt: archived ? () => now : () => null,
      );
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    } on E2eeFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }
}
