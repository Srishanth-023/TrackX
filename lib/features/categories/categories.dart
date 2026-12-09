import 'dart:math';

import 'package:flutter/material.dart';

import '../ledger/ledger.dart';

const maxCategoriesPerKind = 50;
const maxCategoryNameLength = 32;
const uncategorizedCategoryId = 'uncategorized';
const uncategorizedCategoryName = 'Uncategorized';

enum CategoryKind {
  credit('Credit'),
  debit('Debit');

  const CategoryKind(this.label);
  final String label;

  EntryKind get entryKind =>
      this == credit ? EntryKind.credit : EntryKind.debit;

  static CategoryKind? fromEntryKind(EntryKind kind) => switch (kind) {
    EntryKind.credit => CategoryKind.credit,
    EntryKind.debit => CategoryKind.debit,
    _ => null,
  };

  static CategoryKind? fromStorage(Object? raw) =>
      CategoryKind.values.where((v) => v.name == raw).firstOrNull;
}

bool isValidCategoryId(String id) =>
    RegExp(r'^cat_(cr|db|u)_[a-z0-9_]{2,32}$').hasMatch(id);

String newCustomCategoryId() {
  final random = Random.secure();
  final buffer = StringBuffer('cat_u_');
  for (var i = 0; i < 12; i++) {
    buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

enum CategoryIcon {
  salary('Salary / Work', Icons.work_outline_rounded),
  allowance('Allowance', Icons.account_balance_wallet_outlined),
  freelance('Freelance', Icons.laptop_mac_outlined),
  business('Business', Icons.storefront_outlined),
  gift('Gifts', Icons.redeem_outlined),
  investment('Investments', Icons.trending_up_rounded),
  incomeOther('Other income', Icons.attach_money_rounded),
  food('Food & Dining', Icons.restaurant_outlined),
  groceries('Groceries', Icons.shopping_basket_outlined),
  fuel('Petrol / Fuel', Icons.local_gas_station_outlined),
  transport('Transportation', Icons.directions_bus_outlined),
  shopping('Shopping', Icons.shopping_bag_outlined),
  medical('Medical bills', Icons.medical_services_outlined),
  education('Education', Icons.school_outlined),
  entertainment('Entertainment', Icons.movie_outlined),
  bills('Bills & Utilities', Icons.receipt_long_outlined),
  rent('Rent & Housing', Icons.home_outlined),
  subscription('Subscriptions', Icons.subscriptions_outlined),
  savings('Savings', Icons.savings_outlined),
  travel('Travel', Icons.flight_outlined),
  fitness('Fitness', Icons.fitness_center_outlined),
  coffee('Coffee & Snacks', Icons.coffee_outlined),
  phone('Mobile & Internet', Icons.phone_android_outlined),
  other('Other', Icons.category_outlined);

  const CategoryIcon(this.label, this.iconData);
  final String label;
  final IconData iconData;

  static CategoryIcon fromStorage(Object? raw) =>
      CategoryIcon.values.where((v) => v.name == raw).firstOrNull ??
      CategoryIcon.other;
}

enum CategoryColor {
  indigo('Indigo', Color(0xFF4338CA), Color(0xFFA5B4FC)),
  emerald('Emerald', Color(0xFF15803D), Color(0xFF86EFAC)),
  teal('Teal', Color(0xFF0F766E), Color(0xFF5EEAD4)),
  amber('Amber', Color(0xFFB45309), Color(0xFFFCD34D)),
  rose('Rose', Color(0xFFBE123C), Color(0xFFFDA4AF)),
  slate('Slate', Color(0xFF334155), Color(0xFFCBD5E1)),
  violet('Violet', Color(0xFF6D28D9), Color(0xFFC4B5FD)),
  cyan('Cyan', Color(0xFF0E7490), Color(0xFF67E8F9));

  const CategoryColor(this.label, this.lightColor, this.darkColor);
  final String label;
  final Color lightColor;
  final Color darkColor;

  Color resolve(Brightness brightness) =>
      brightness == Brightness.dark ? darkColor : lightColor;

  static CategoryColor fromStorage(Object? raw) =>
      CategoryColor.values.where((v) => v.name == raw).firstOrNull ??
      CategoryColor.indigo;
}

String? validateCategoryName(
  String raw, {
  required CategoryKind kind,
  Iterable<TransactionCategory> existing = const [],
  String? excludeId,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return 'Enter a category name.';
  if (trimmed.runes.length > maxCategoryNameLength) {
    return 'Use up to $maxCategoryNameLength characters for a category name.';
  }
  if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
    return 'Remove control characters from the category name.';
  }
  final normalized = trimmed.toLowerCase();
  if (normalized == uncategorizedCategoryId ||
      normalized == uncategorizedCategoryName.toLowerCase()) {
    return '“Uncategorized” is reserved.';
  }
  for (final other in existing) {
    if (other.kind != kind || other.id == excludeId) continue;
    if (other.name.trim().toLowerCase() == normalized) {
      return other.archived
          ? 'An archived ${kind.label.toLowerCase()} category already uses that name.'
          : 'Another ${kind.label.toLowerCase()} category already uses that name.';
    }
  }
  return null;
}

class TransactionCategory {
  const TransactionCategory({
    required this.id,
    required this.kind,
    required this.name,
    required this.icon,
    required this.color,
    required this.sortOrder,
    this.isDefault = false,
    this.archived = false,
    this.createdAt,
    this.updatedAt,
    this.archivedAt,
  });

  final String id;
  final CategoryKind kind;
  final String name;
  final CategoryIcon icon;
  final CategoryColor color;
  final int sortOrder;
  final bool isDefault;
  final bool archived;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? archivedAt;

  TransactionCategory copyWith({
    String? name,
    CategoryIcon? icon,
    CategoryColor? color,
    int? sortOrder,
    bool? archived,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? Function()? archivedAt,
  }) => TransactionCategory(
    id: id,
    kind: kind,
    name: name ?? this.name,
    icon: icon ?? this.icon,
    color: color ?? this.color,
    sortOrder: sortOrder ?? this.sortOrder,
    isDefault: isDefault,
    archived: archived ?? this.archived,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    archivedAt: archivedAt != null ? archivedAt() : this.archivedAt,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    'icon': icon.name,
    'color': color.name,
    'sortOrder': sortOrder,
    'isDefault': isDefault,
    'archived': archived,
    'createdAt': createdAt?.millisecondsSinceEpoch,
    'updatedAt': updatedAt?.millisecondsSinceEpoch,
    'archivedAt': archivedAt?.millisecondsSinceEpoch,
  };

  factory TransactionCategory.fromJson(Map<String, dynamic> json) {
    final kind = CategoryKind.fromStorage(json['kind']);
    if (kind == null) throw const FormatException('Invalid category kind.');
    final id = json['id'] as String?;
    final name = json['name'] as String?;
    if (id == null || !isValidCategoryId(id) || name == null || name.isEmpty) {
      throw const FormatException('Invalid category record.');
    }
    return TransactionCategory(
      id: id,
      kind: kind,
      name: name,
      icon: CategoryIcon.fromStorage(json['icon']),
      color: CategoryColor.fromStorage(json['color']),
      sortOrder: (json['sortOrder'] as num?)?.toInt() ?? 0,
      isDefault: json['isDefault'] as bool? ?? false,
      archived: json['archived'] as bool? ?? false,
      createdAt: json['createdAt'] is int
          ? DateTime.fromMillisecondsSinceEpoch(
              json['createdAt'] as int,
              isUtc: true,
            )
          : null,
      updatedAt: json['updatedAt'] is int
          ? DateTime.fromMillisecondsSinceEpoch(
              json['updatedAt'] as int,
              isUtc: true,
            )
          : null,
      archivedAt: json['archivedAt'] is int
          ? DateTime.fromMillisecondsSinceEpoch(
              json['archivedAt'] as int,
              isUtc: true,
            )
          : null,
    );
  }
}

abstract final class DefaultCategoryCatalog {
  static const List<TransactionCategory> creditDefaults = [
    TransactionCategory(
      id: 'cat_cr_salary',
      kind: CategoryKind.credit,
      name: 'Salary',
      icon: CategoryIcon.salary,
      color: CategoryColor.emerald,
      sortOrder: 0,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_allowance',
      kind: CategoryKind.credit,
      name: 'Allowance',
      icon: CategoryIcon.allowance,
      color: CategoryColor.teal,
      sortOrder: 1,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_freelance',
      kind: CategoryKind.credit,
      name: 'Freelance',
      icon: CategoryIcon.freelance,
      color: CategoryColor.indigo,
      sortOrder: 2,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_business',
      kind: CategoryKind.credit,
      name: 'Business',
      icon: CategoryIcon.business,
      color: CategoryColor.cyan,
      sortOrder: 3,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_gifts',
      kind: CategoryKind.credit,
      name: 'Gifts',
      icon: CategoryIcon.gift,
      color: CategoryColor.rose,
      sortOrder: 4,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_investment_returns',
      kind: CategoryKind.credit,
      name: 'Investment returns',
      icon: CategoryIcon.investment,
      color: CategoryColor.violet,
      sortOrder: 5,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_cr_other_income',
      kind: CategoryKind.credit,
      name: 'Other income',
      icon: CategoryIcon.incomeOther,
      color: CategoryColor.slate,
      sortOrder: 6,
      isDefault: true,
    ),
  ];

  static const List<TransactionCategory> debitDefaults = [
    TransactionCategory(
      id: 'cat_db_food',
      kind: CategoryKind.debit,
      name: 'Food',
      icon: CategoryIcon.food,
      color: CategoryColor.amber,
      sortOrder: 0,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_groceries',
      kind: CategoryKind.debit,
      name: 'Groceries',
      icon: CategoryIcon.groceries,
      color: CategoryColor.emerald,
      sortOrder: 1,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_petrol_fuel',
      kind: CategoryKind.debit,
      name: 'Petrol / Fuel',
      icon: CategoryIcon.fuel,
      color: CategoryColor.rose,
      sortOrder: 2,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_transportation',
      kind: CategoryKind.debit,
      name: 'Transportation',
      icon: CategoryIcon.transport,
      color: CategoryColor.cyan,
      sortOrder: 3,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_shopping',
      kind: CategoryKind.debit,
      name: 'Shopping',
      icon: CategoryIcon.shopping,
      color: CategoryColor.violet,
      sortOrder: 4,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_medical_bills',
      kind: CategoryKind.debit,
      name: 'Medical bills',
      icon: CategoryIcon.medical,
      color: CategoryColor.rose,
      sortOrder: 5,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_education',
      kind: CategoryKind.debit,
      name: 'Education',
      icon: CategoryIcon.education,
      color: CategoryColor.indigo,
      sortOrder: 6,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_entertainment',
      kind: CategoryKind.debit,
      name: 'Entertainment',
      icon: CategoryIcon.entertainment,
      color: CategoryColor.teal,
      sortOrder: 7,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_bills_utilities',
      kind: CategoryKind.debit,
      name: 'Bills & utilities',
      icon: CategoryIcon.bills,
      color: CategoryColor.amber,
      sortOrder: 8,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_rent',
      kind: CategoryKind.debit,
      name: 'Rent',
      icon: CategoryIcon.rent,
      color: CategoryColor.indigo,
      sortOrder: 9,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_subscriptions',
      kind: CategoryKind.debit,
      name: 'Subscriptions',
      icon: CategoryIcon.subscription,
      color: CategoryColor.violet,
      sortOrder: 10,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_investments',
      kind: CategoryKind.debit,
      name: 'Investments',
      icon: CategoryIcon.savings,
      color: CategoryColor.emerald,
      sortOrder: 11,
      isDefault: true,
    ),
    TransactionCategory(
      id: 'cat_db_other_expenses',
      kind: CategoryKind.debit,
      name: 'Other expenses',
      icon: CategoryIcon.other,
      color: CategoryColor.slate,
      sortOrder: 12,
      isDefault: true,
    ),
  ];

  static final List<TransactionCategory> allDefaults = [
    ...creditDefaults,
    ...debitDefaults,
  ];

  static List<TransactionCategory> defaultsFor(CategoryKind kind) =>
      kind == CategoryKind.credit ? creditDefaults : debitDefaults;

  static TransactionCategory? byId(String id) =>
      allDefaults.where((c) => c.id == id).firstOrNull;

  static List<TransactionCategory> mergeWithOverrides(
    Iterable<TransactionCategory> stored, {
    CategoryKind? kind,
  }) {
    final merged = <String, TransactionCategory>{
      for (final def in (kind == null ? allDefaults : defaultsFor(kind)))
        def.id: def,
    };
    for (final item in stored) {
      if (kind != null && item.kind != kind) continue;
      merged[item.id] = item;
    }
    final list = merged.values.toList()
      ..sort((a, b) {
        if (a.kind != b.kind) return a.kind.index.compareTo(b.kind.index);
        if (a.archived != b.archived) return a.archived ? 1 : -1;
        final order = a.sortOrder.compareTo(b.sortOrder);
        if (order != 0) return order;
        return a.id.compareTo(b.id);
      });
    return List.unmodifiable(list);
  }
}

class CategoryRegistry {
  CategoryRegistry(Iterable<TransactionCategory> categories)
    : all = List.unmodifiable(
        DefaultCategoryCatalog.mergeWithOverrides(categories),
      ),
      _byId = {
        for (final item in DefaultCategoryCatalog.mergeWithOverrides(
          categories,
        ))
          item.id: item,
      };

  factory CategoryRegistry.defaults() => CategoryRegistry(const []);

  final List<TransactionCategory> all;
  final Map<String, TransactionCategory> _byId;

  List<TransactionCategory> activeFor(CategoryKind kind) =>
      all.where((c) => c.kind == kind && !c.archived).toList(growable: false);

  List<TransactionCategory> archivedFor(CategoryKind kind) =>
      all.where((c) => c.kind == kind && c.archived).toList(growable: false);

  TransactionCategory? byId(String? id) => id == null ? null : _byId[id];

  TransactionCategory resolveForEntry(
    LedgerEntry entry, {
    bool useSnapshot = false,
  }) {
    final kind = CategoryKind.fromEntryKind(entry.kind) ?? CategoryKind.debit;
    final catId = entry.categoryId;
    if (catId == null || catId.isEmpty) {
      return TransactionCategory(
        id: uncategorizedCategoryId,
        kind: kind,
        name: uncategorizedCategoryName,
        icon: CategoryIcon.other,
        color: CategoryColor.slate,
        sortOrder: 999,
      );
    }
    final found = _byId[catId];
    if (found != null) {
      if (useSnapshot && (entry.categoryNameSnapshot?.isNotEmpty ?? false)) {
        return found.copyWith(name: entry.categoryNameSnapshot);
      }
      return found;
    }
    return TransactionCategory(
      id: catId,
      kind: kind,
      name: (entry.categoryNameSnapshot?.isNotEmpty ?? false)
          ? entry.categoryNameSnapshot!
          : uncategorizedCategoryName,
      icon: CategoryIcon.other,
      color: CategoryColor.slate,
      sortOrder: 999,
      archived: true,
    );
  }
}

class CategoryFailure implements Exception {
  const CategoryFailure(this.message);
  final String message;
}

abstract interface class CategoryRepository {
  Future<List<TransactionCategory>> fetchCategories({
    CategoryKind? kind,
    bool includeArchived = true,
  });

  Future<TransactionCategory> createCategory({
    required CategoryKind kind,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  });

  Future<TransactionCategory> updateCategory({
    required String id,
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  });

  Future<void> reorderCategories(CategoryKind kind, List<String> orderedIds);

  Future<TransactionCategory> archiveCategory(String id);

  Future<TransactionCategory> restoreCategory(String id);
}
