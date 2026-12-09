import 'package:cloud_firestore/cloud_firestore.dart';

import '../core/firestore_requests.dart';
import '../features/categories/categories.dart';

class FirebaseCategoryRepository implements CategoryRepository {
  FirebaseCategoryRepository(FirebaseFirestore firestore, String uid)
    : _user = firestore.collection('users').doc(uid),
      _requests = FirestoreRequests.forDatabase(firestore);

  final DocumentReference<Map<String, dynamic>> _user;
  final FirestoreRequests _requests;

  CollectionReference<Map<String, dynamic>> get _categories =>
      _user.collection('categories');

  Future<({List<TransactionCategory> merged, Set<String> persistedIds})>
  _loadServer() async {
    const server = GetOptions(source: Source.server);
    final snap = await _requests.read(() => _categories.limit(100).get(server));
    final stored = <TransactionCategory>[];
    final persisted = <String>{};
    for (final doc in snap.docs) {
      final parsed = _decodeDoc(doc);
      if (parsed != null) {
        stored.add(parsed);
        persisted.add(doc.id);
      }
    }
    return (
      merged: DefaultCategoryCatalog.mergeWithOverrides(stored),
      persistedIds: persisted,
    );
  }

  TransactionCategory? _decodeDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    if (data == null || !isValidCategoryId(doc.id)) return null;
    final schemaVersion = data['schemaVersion'];
    final kind = CategoryKind.fromStorage(data['kind']);
    final name = data['name'];
    if (schemaVersion is! int ||
        schemaVersion != 1 ||
        kind == null ||
        name is! String ||
        name.trim().isEmpty) {
      return null;
    }
    final createdAt = data['createdAt'];
    final updatedAt = data['updatedAt'];
    final archivedAt = data['archivedAt'];
    return TransactionCategory(
      id: doc.id,
      kind: kind,
      name: name,
      icon: CategoryIcon.fromStorage(data['icon']),
      color: CategoryColor.fromStorage(data['color']),
      sortOrder: (data['sortOrder'] as num?)?.toInt() ?? 0,
      isDefault: data['isDefault'] as bool? ?? false,
      archived: data['archived'] as bool? ?? false,
      createdAt: createdAt is Timestamp ? createdAt.toDate().toUtc() : null,
      updatedAt: updatedAt is Timestamp ? updatedAt.toDate().toUtc() : null,
      archivedAt: archivedAt is Timestamp ? archivedAt.toDate().toUtc() : null,
    );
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
      final now = DateTime.now().toUtc();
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
      if (loaded.persistedIds.contains(id)) {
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
        if (loaded.persistedIds.contains(id)) {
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
      final ref = _categories.doc(id);
      if (loaded.persistedIds.contains(id)) {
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
      final now = DateTime.now().toUtc();
      return target.copyWith(
        archived: archived,
        updatedAt: now,
        archivedAt: archived ? () => now : () => null,
      );
    } on FirestoreFailure catch (error) {
      throw CategoryFailure(error.message);
    }
  }
}
