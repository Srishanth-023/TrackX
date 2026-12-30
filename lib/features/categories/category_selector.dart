import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'categories.dart';

class CategoryBadge extends StatelessWidget {
  const CategoryBadge({
    super.key,
    required this.icon,
    required this.color,
    this.size = 32,
  });

  final CategoryIcon icon;
  final CategoryColor color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final resolved = color.resolve(Theme.of(context).brightness);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: resolved.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(icon.iconData, size: size * 0.56, color: resolved),
    );
  }
}

class CategoryEditorSheet extends StatefulWidget {
  const CategoryEditorSheet({
    super.key,
    required this.kind,
    required this.existing,
    this.editing,
    required this.onSave,
  });

  final CategoryKind kind;
  final List<TransactionCategory> existing;
  final TransactionCategory? editing;
  final Future<TransactionCategory> Function({
    required String name,
    required CategoryIcon icon,
    required CategoryColor color,
  })
  onSave;

  static Future<TransactionCategory?> show(
    BuildContext context, {
    required CategoryKind kind,
    required List<TransactionCategory> existing,
    TransactionCategory? editing,
    required Future<TransactionCategory> Function({
      required String name,
      required CategoryIcon icon,
      required CategoryColor color,
    })
    onSave,
  }) => showModalBottomSheet<TransactionCategory>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => CategoryEditorSheet(
      kind: kind,
      existing: existing,
      editing: editing,
      onSave: onSave,
    ),
  );

  @override
  State<CategoryEditorSheet> createState() => _CategoryEditorSheetState();
}

class _CategoryEditorSheetState extends State<CategoryEditorSheet> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.editing?.name ?? '');
  late CategoryIcon _icon =
      widget.editing?.icon ??
      (widget.kind == CategoryKind.credit
          ? CategoryIcon.incomeOther
          : CategoryIcon.other);
  late CategoryColor _color =
      widget.editing?.color ??
      (widget.kind == CategoryKind.credit
          ? CategoryColor.emerald
          : CategoryColor.indigo);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || _form.currentState?.validate() != true) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.onSave(
        name: _name.text.trim(),
        icon: _icon,
        color: _color,
      );
      if (mounted) Navigator.of(context).pop(result);
    } on CategoryFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'TrackX couldn’t save this category. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final editing = widget.editing != null;
    return FinanceSheet(
      title: editing
          ? 'Customize category'
          : 'New ${widget.kind.label.toLowerCase()} category',
      body: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CategoryBadge(icon: _icon, color: _color, size: 42),
                const SizedBox(width: TrackXSpace.m),
                Expanded(
                  child: TextFormField(
                    controller: _name,
                    enabled: !_saving,
                    autofocus: !editing,
                    maxLength: maxCategoryNameLength,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Category name',
                      counterText: '',
                    ),
                    validator: (value) => validateCategoryName(
                      value ?? '',
                      kind: widget.kind,
                      existing: widget.existing,
                      excludeId: widget.editing?.id,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: TrackXSpace.l),
            Text('Color', style: theme.textTheme.labelLarge),
            const SizedBox(height: TrackXSpace.s),
            Wrap(
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.s,
              children: [
                for (final color in CategoryColor.values)
                  Semantics(
                    label: '${color.label} color',
                    selected: color == _color,
                    button: true,
                    child: InkWell(
                      onTap: _saving
                          ? null
                          : () => setState(() => _color = color),
                      borderRadius: BorderRadius.circular(20),
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.resolve(theme.brightness),
                          border: Border.all(
                            color: color == _color
                                ? colors.onSurface
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                        child: color == _color
                            ? const Icon(
                                Icons.check,
                                size: 18,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: TrackXSpace.l),
            Text('Icon', style: theme.textTheme.labelLarge),
            const SizedBox(height: TrackXSpace.s),
            Wrap(
              spacing: TrackXSpace.s,
              runSpacing: TrackXSpace.s,
              children: [
                for (final icon in CategoryIcon.values)
                  Semantics(
                    label: icon.label,
                    selected: icon == _icon,
                    button: true,
                    child: InkWell(
                      onTap: _saving
                          ? null
                          : () => setState(() => _icon = icon),
                      borderRadius: BorderRadius.circular(12),
                      child: AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: icon == _icon
                              ? _color
                                    .resolve(theme.brightness)
                                    .withValues(alpha: 0.18)
                              : colors.surfaceContainerHighest.withValues(
                                  alpha: 0.5,
                                ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: icon == _icon
                                ? _color.resolve(theme.brightness)
                                : colors.outlineVariant,
                            width: icon == _icon ? 1.8 : 1,
                          ),
                        ),
                        child: Icon(
                          icon.iconData,
                          size: 22,
                          color: icon == _icon
                              ? _color.resolve(theme.brightness)
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (_error case final error?) ...[
              const SizedBox(height: TrackXSpace.m),
              Text(
                error,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}

class CategoryPickerSheet extends StatefulWidget {
  const CategoryPickerSheet({
    super.key,
    required this.kind,
    required this.categories,
    this.selectedId,
    this.repository,
    this.onCreated,
  });

  final CategoryKind kind;
  final List<TransactionCategory> categories;
  final String? selectedId;
  final CategoryRepository? repository;
  final ValueChanged<TransactionCategory>? onCreated;

  static Future<({String? id, String? name, bool cleared})?> show(
    BuildContext context, {
    required CategoryKind kind,
    required List<TransactionCategory> categories,
    String? selectedId,
    CategoryRepository? repository,
    ValueChanged<TransactionCategory>? onCreated,
  }) => showModalBottomSheet<({String? id, String? name, bool cleared})>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => CategoryPickerSheet(
      kind: kind,
      categories: categories,
      selectedId: selectedId,
      repository: repository,
      onCreated: onCreated,
    ),
  );

  @override
  State<CategoryPickerSheet> createState() => _CategoryPickerSheetState();
}

class _CategoryPickerSheetState extends State<CategoryPickerSheet> {
  final _search = TextEditingController();
  late final List<TransactionCategory> _all = widget.categories;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _createNew() async {
    final repo = widget.repository;
    if (repo == null) return;
    final created = await CategoryEditorSheet.show(
      context,
      kind: widget.kind,
      existing: _all.where((c) => c.kind == widget.kind).toList(),
      onSave: ({required name, required icon, required color}) =>
          repo.createCategory(
            kind: widget.kind,
            name: name,
            icon: icon,
            color: color,
          ),
    );
    if (created == null || !mounted) return;
    widget.onCreated?.call(created);
    Navigator.of(context)
        .pop((id: created.id, name: created.name, cleared: false));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = _all
        .where((c) => c.kind == widget.kind && !c.archived)
        .where(
          (c) =>
              _query.isEmpty ||
              c.name.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList(growable: false);

    return FinanceSheet(
      title: '${widget.kind.label} category',
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _search,
            onChanged: (value) => setState(() => _query = value.trim()),
            decoration: InputDecoration(
              hintText: 'Search categories…',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    ),
            ),
          ),
          const SizedBox(height: TrackXSpace.m),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const CategoryBadge(
              icon: CategoryIcon.other,
              color: CategoryColor.slate,
            ),
            title: const Text('Uncategorized (None)'),
            trailing: widget.selectedId == null
                ? Icon(Icons.check_rounded, color: colors.primary)
                : null,
            onTap: () =>
                Navigator.of(context)
                    .pop((id: null, name: null, cleared: true)),
          ),
          if (widget.repository != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: colors.primaryContainer,
                child: Icon(
                  Icons.add,
                  size: 18,
                  color: colors.onPrimaryContainer,
                ),
              ),
              title: Text(
                'Create new ${widget.kind.label.toLowerCase()} category',
                style: TextStyle(
                  color: colors.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              onTap: _createNew,
            ),
          const Divider(height: TrackXSpace.m),
          if (active.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: TrackXSpace.l),
              child: Text(
                'No matching ${widget.kind.label.toLowerCase()} categories.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: active.length,
                itemBuilder: (context, index) {
                  final cat = active[index];
                  final selected = cat.id == widget.selectedId;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CategoryBadge(icon: cat.icon, color: cat.color),
                    title: Text(cat.name),
                    trailing: selected
                        ? Icon(Icons.check_rounded, color: colors.primary)
                        : null,
                    onTap: () =>
                        Navigator.of(context)
                            .pop((id: cat.id, name: cat.name, cleared: false)),
                  );
                },
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class CompactCategorySelector extends StatelessWidget {
  const CompactCategorySelector({
    super.key,
    required this.kind,
    required this.categories,
    required this.selectedId,
    this.snapshotName,
    this.enabled = true,
    this.repository,
    required this.onSelected,
    this.onCreated,
  });

  final CategoryKind kind;
  final List<TransactionCategory> categories;
  final String? selectedId;
  final String? snapshotName;
  final bool enabled;
  final CategoryRepository? repository;
  final ValueChanged<({String? id, String? name})> onSelected;
  final ValueChanged<TransactionCategory>? onCreated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final brightness = theme.brightness;
    final active = categories
        .where((c) => c.kind == kind && !c.archived)
        .toList(growable: false);
    final selectedCat = selectedId == null
        ? null
        : categories.where((c) => c.id == selectedId).firstOrNull;
    final displayChips = <TransactionCategory>[
      if (selectedCat != null && !active.any((c) => c.id == selectedCat.id))
        selectedCat,
      ...active.take(6),
    ];

    Future<void> openAll() async {
      if (!enabled) return;
      final choice = await CategoryPickerSheet.show(
        context,
        kind: kind,
        categories: categories,
        selectedId: selectedId,
        repository: repository,
        onCreated: onCreated,
      );
      if (choice != null) {
        onSelected((id: choice.id, name: choice.name));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: TrackXSpace.s,
          runSpacing: TrackXSpace.xs,
          children: [
            Text('Category (optional)', style: theme.textTheme.labelLarge),
            TextButton.icon(
              onPressed: enabled ? openAll : null,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: TrackXSpace.s),
              ),
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: Text(
                selectedCat != null || selectedId != null
                    ? 'Change'
                    : 'Browse all',
              ),
            ),
          ],
        ),
        const SizedBox(height: TrackXSpace.xs),
        if (selectedId != null && selectedCat == null)
          Padding(
            padding: const EdgeInsets.only(bottom: TrackXSpace.xs),
            child: InputChip(
              avatar: const Icon(Icons.category_outlined, size: 16),
              label: Text(snapshotName ?? 'Previous category'),
              selected: true,
              onDeleted: enabled
                  ? () => onSelected((id: null, name: null))
                  : null,
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final cat in displayChips)
                Padding(
                  padding: const EdgeInsets.only(right: TrackXSpace.s),
                  child: FilterChip(
                    avatar: Icon(
                      cat.icon.iconData,
                      size: 16,
                      color: cat.color.resolve(brightness),
                    ),
                    label: Text(
                      '${cat.name}${cat.archived ? ' (Archived)' : ''}',
                    ),
                    selected: cat.id == selectedId,
                    showCheckmark: false,
                    onSelected: enabled
                        ? (isSelected) => onSelected(
                            isSelected
                                ? (id: cat.id, name: cat.name)
                                : (id: null, name: null),
                          )
                        : null,
                  ),
                ),
              if (repository != null)
                ActionChip(
                  avatar: Icon(Icons.add, size: 16, color: colors.primary),
                  label: const Text('New'),
                  onPressed: enabled
                      ? () async {
                          final created = await CategoryEditorSheet.show(
                            context,
                            kind: kind,
                            existing: categories
                                .where((c) => c.kind == kind)
                                .toList(),
                            onSave:
                                ({
                                  required name,
                                  required icon,
                                  required color,
                                }) => repository!.createCategory(
                                  kind: kind,
                                  name: name,
                                  icon: icon,
                                  color: color,
                                ),
                          );
                          if (created != null) {
                            onCreated?.call(created);
                            onSelected((id: created.id, name: created.name));
                          }
                        }
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}
