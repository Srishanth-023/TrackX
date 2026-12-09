import 'package:flutter/material.dart';

import '../../app/finance_widgets.dart';
import '../../app/trackx_theme.dart';
import 'categories.dart';
import 'category_selector.dart';

class ManageCategoriesPage extends StatefulWidget {
  const ManageCategoriesPage({
    super.key,
    required this.repository,
    this.initialKind = CategoryKind.debit,
    this.onChanged,
  });

  final CategoryRepository repository;
  final CategoryKind initialKind;
  final VoidCallback? onChanged;

  @override
  State<ManageCategoriesPage> createState() => _ManageCategoriesPageState();
}

class _ManageCategoriesPageState extends State<ManageCategoriesPage> {
  late CategoryKind _kind = widget.initialKind;
  final _search = TextEditingController();
  List<TransactionCategory> _all = DefaultCategoryCatalog.allDefaults;
  bool _loading = true;
  bool _busy = false;
  bool _showArchived = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.repository.fetchCategories(
        includeArchived: true,
      );
      if (!mounted) return;
      setState(() {
        _all = list;
        _loading = false;
      });
    } on CategoryFailure catch (failure) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = failure.message;
        });
      }
    }
  }

  List<TransactionCategory> get _kindAll =>
      _all.where((c) => c.kind == _kind).toList(growable: false);

  List<TransactionCategory> get _active =>
      _kindAll.where((c) => !c.archived).toList(growable: false);

  List<TransactionCategory> get _archived =>
      _kindAll.where((c) => c.archived).toList(growable: false);

  Future<void> _createCategory() async {
    final created = await CategoryEditorSheet.show(
      context,
      kind: _kind,
      existing: _kindAll,
      onSave: ({required name, required icon, required color}) => widget
          .repository
          .createCategory(kind: _kind, name: name, icon: icon, color: color),
    );
    if (created == null || !mounted) return;
    widget.onChanged?.call();
    await _load();
  }

  Future<void> _editCategory(TransactionCategory category) async {
    final updated = await CategoryEditorSheet.show(
      context,
      kind: category.kind,
      existing: _kindAll,
      editing: category,
      onSave: ({required name, required icon, required color}) =>
          widget.repository.updateCategory(
            id: category.id,
            name: name,
            icon: icon,
            color: color,
          ),
    );
    if (updated == null || !mounted) return;
    widget.onChanged?.call();
    await _load();
  }

  Future<void> _toggleArchive(TransactionCategory category) async {
    if (_busy) return;
    if (!category.archived && _active.length <= 1) {
      setState(
        () => _error =
            'Keep at least one active ${category.kind.label.toLowerCase()} category.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (category.archived) {
        await widget.repository.restoreCategory(category.id);
      } else {
        await widget.repository.archiveCategory(category.id);
      }
      widget.onChanged?.call();
      await _load();
    } on CategoryFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onReorderItem(int oldIndex, int newIndex) async {
    if (_busy) return;
    final current = List<TransactionCategory>.of(_active);
    final moved = current.removeAt(oldIndex);
    current.insert(newIndex, moved);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.reorderCategories(
        _kind,
        current.map((c) => c.id).toList(growable: false),
      );
      widget.onChanged?.call();
      await _load();
    } on CategoryFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final query = _search.text.trim().toLowerCase();
    final filteredActive = _active
        .where((c) => query.isEmpty || c.name.toLowerCase().contains(query))
        .toList(growable: false);
    final filteredArchived = _archived
        .where((c) => query.isEmpty || c.name.toLowerCase().contains(query))
        .toList(growable: false);

    return Scaffold(
      appBar: AppBar(title: const Text('Manage categories')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || _loading ? null : _createCategory,
        icon: const Icon(Icons.add),
        label: Text('New ${_kind.label.toLowerCase()}'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            TrackXSpace.gutter,
            TrackXSpace.m,
            TrackXSpace.gutter,
            96,
          ),
          children: [
            SegmentedButton<CategoryKind>(
              segments: const [
                ButtonSegment(
                  value: CategoryKind.debit,
                  icon: Icon(Icons.north_east, size: 16),
                  label: Text('Debit categories'),
                ),
                ButtonSegment(
                  value: CategoryKind.credit,
                  icon: Icon(Icons.south_west, size: 16),
                  label: Text('Credit categories'),
                ),
              ],
              selected: {_kind},
              showSelectedIcon: false,
              onSelectionChanged: (sel) => setState(() {
                _kind = sel.single;
                _error = null;
              }),
            ),
            const SizedBox(height: TrackXSpace.m),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Search ${_kind.label.toLowerCase()} categories…',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _search.clear();
                          setState(() {});
                        },
                      ),
              ),
            ),
            const SizedBox(height: TrackXSpace.s),
            Text(
              'Drag handles to reorder. Archived categories stay visible in past history and reports without cluttering new entries.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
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
            const SizedBox(height: TrackXSpace.m),
            if (_loading)
              const FinanceSkeleton(label: 'Loading categories')
            else if (filteredActive.isEmpty)
              FinanceState(
                icon: Icons.category_outlined,
                title: query.isEmpty
                    ? 'No active ${_kind.label.toLowerCase()} categories.'
                    : 'No matching categories.',
                detail: query.isEmpty
                    ? 'Create one or restore an archived category below.'
                    : 'Try a different search term.',
              )
            else if (query.isEmpty)
              ReorderableListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: _onReorderItem,
                itemCount: filteredActive.length,
                itemBuilder: (context, index) => _CategoryTile(
                  key: ValueKey(filteredActive[index].id),
                  category: filteredActive[index],
                  reorderIndex: index,
                  busy: _busy,
                  onEdit: () => _editCategory(filteredActive[index]),
                  onToggleArchive: () => _toggleArchive(filteredActive[index]),
                ),
              )
            else
              Column(
                children: [
                  for (final cat in filteredActive)
                    _CategoryTile(
                      key: ValueKey(cat.id),
                      category: cat,
                      busy: _busy,
                      onEdit: () => _editCategory(cat),
                      onToggleArchive: () => _toggleArchive(cat),
                    ),
                ],
              ),
            if (filteredArchived.isNotEmpty) ...[
              const SizedBox(height: TrackXSpace.l),
              InkWell(
                onTap: () => setState(() => _showArchived = !_showArchived),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: TrackXSpace.s),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Archived (${filteredArchived.length})',
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      Icon(
                        _showArchived ? Icons.expand_less : Icons.expand_more,
                      ),
                    ],
                  ),
                ),
              ),
              if (_showArchived)
                for (final cat in filteredArchived)
                  _CategoryTile(
                    key: ValueKey('arch_${cat.id}'),
                    category: cat,
                    busy: _busy,
                    onEdit: () => _editCategory(cat),
                    onToggleArchive: () => _toggleArchive(cat),
                  ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    super.key,
    required this.category,
    this.reorderIndex,
    required this.busy,
    required this.onEdit,
    required this.onToggleArchive,
  });

  final TransactionCategory category;
  final int? reorderIndex;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onToggleArchive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: TrackXSpace.s),
      child: FinancePanel(
        padding: const EdgeInsets.symmetric(
          horizontal: TrackXSpace.m,
          vertical: TrackXSpace.s,
        ),
        child: Row(
          children: [
            CategoryBadge(icon: category.icon, color: category.color),
            const SizedBox(width: TrackXSpace.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    category.name,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    category.archived
                        ? 'Archived · kept in history'
                        : (category.isDefault ? 'Default' : 'Custom'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Customize ${category.name}',
              onPressed: busy ? null : onEdit,
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
            IconButton(
              tooltip: category.archived
                  ? 'Restore ${category.name}'
                  : 'Archive ${category.name}',
              onPressed: busy ? null : onToggleArchive,
              icon: Icon(
                category.archived
                    ? Icons.unarchive_outlined
                    : Icons.archive_outlined,
                size: 20,
              ),
            ),
            if (reorderIndex != null)
              ReorderableDragStartListener(
                index: reorderIndex!,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.drag_handle,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
