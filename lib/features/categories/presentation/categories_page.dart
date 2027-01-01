import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:poul_commun/poul_commun.dart';

import '../../../data/providers.dart';
import '../../../domain/entities/event_category.dart';
import '../../../l10n/generated/app_localizations.dart';
import 'color_palette.dart';

class CategoriesPage extends ConsumerWidget {
  const CategoriesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final categories = ref.watch(categoriesProvider).value ?? const [];
    final repository = ref.read(categoryRepositoryProvider);

    Future<void> create([EventCategory? parent]) async {
      final result = await _editCategory(
        context,
        null,
        categories,
        parent: parent,
      );
      if (result == null) return;
      await repository.create(
        name: result.name,
        color: result.color,
        parentId: result.parentId,
      );
    }

    return PoulScaffold(
      appBar: AppBar(title: Text(l10n.categories)),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: Text(l10n.newCategory),
        onPressed: create,
      ),
      body: PoulList(
        children: [
          // Each one is followed by what is in it.
          for (final c in categories)
            ListTile(
              key: ValueKey(c.id),
              contentPadding: EdgeInsetsDirectional.only(
                start: c.parentId == null ? 16 : 48,
                end: 8,
              ),
              leading: CircleAvatar(
                radius: c.parentId == null ? 20 : 14,
                backgroundColor: Color(c.color),
              ),
              title: Text(c.name),
              onTap: () async {
                final result = await _editCategory(context, c, categories);
                if (result == null) return;
                await repository.update(
                  EventCategory(
                    id: c.id,
                    name: result.name,
                    color: result.color,
                    sortOrder: c.sortOrder,
                    parentId: result.parentId,
                  ),
                );
              },
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (c.parentId == null)
                    IconButton(
                      tooltip: l10n.addSubcategory(c.name),
                      icon: const Icon(Icons.add),
                      onPressed: () => create(c),
                    ),
                  IconButton(
                    tooltip: l10n.delete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(context, ref, c, categories),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    EventCategory c,
    List<EventCategory> all,
  ) async {
    final l10n = AppLocalizations.of(context);
    final shared = ref.read(accountProvider)?.signedIn ?? false;
    final parent = all.where((o) => o.id == c.parentId).firstOrNull;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deleteCategoryTitle(c.name)),
        content: Text(
          [
            if (parent != null) ...[
              l10n.deleteSubcategoryBody(parent.name),
              if (shared) l10n.deleteSubcategoryShared(parent.name),
            ] else ...[
              l10n.deleteCategoryBody,
              if (all.any((o) => o.parentId == c.id)) l10n.deleteCategoryInside,
              if (shared)
                l10n.deleteCategoryShared(
                  categoryAfter([
                    for (final other in all)
                      if (other.id != c.id) other.name,
                  ]),
                ),
            ],
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(categoryRepositoryProvider).delete(c.id);
    }
  }
}

typedef _Edited = ({String name, int color, String? parentId});

/// [parent]: where a new one goes at first.
Future<_Edited?> _editCategory(
  BuildContext context,
  EventCategory? category,
  List<EventCategory> all, {
  EventCategory? parent,
}) => showDialog(
  context: context,
  builder: (context) =>
      _CategoryDialog(category: category, all: all, parent: parent),
);

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog({
    required this.category,
    required this.all,
    required this.parent,
  });

  final EventCategory? category;
  final List<EventCategory> all;
  final EventCategory? parent;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final _name = TextEditingController(text: widget.category?.name);
  late int _color =
      widget.category?.color ?? widget.parent?.color ?? paletteColors[5];
  late String? _parent = widget.category?.parentId ?? widget.parent?.id;

  /// A colour that was chosen stays; otherwise a new one takes the colour of
  /// the category it is in.
  late bool _chosen = widget.category != null;
  String? _error;

  /// The names of the others: PoulPoints knows its categories by name.
  late final Set<String> _taken = {
    for (final c in widget.all)
      if (c.id != widget.category?.id) categoryKey(c.name),
  };

  /// One level only: what already has some inside stays a main one.
  late final bool _hasInside = widget.all.any(
    (c) => c.parentId != null && c.parentId == widget.category?.id,
  );
  late final List<EventCategory> _main = [
    for (final c in widget.all)
      if (c.parentId == null && c.id != widget.category?.id) c,
  ];

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).errorEmptyName);
      return;
    }
    if (_taken.contains(categoryKey(name))) {
      setState(() => _error = AppLocalizations.of(context).errorCategoryExists);
      return;
    }
    Navigator.of(context).pop((name: name, color: _color, parentId: _parent));
  }

  void _putIn(String? id) => setState(() {
    _parent = id;
    if (_chosen) return;
    _color = _main.where((c) => c.id == id).firstOrNull?.color ?? _color;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(
        widget.category != null
            ? l10n.editCategory
            : widget.parent != null
            ? l10n.newSubcategory
            : l10n.newCategory,
      ),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n.fieldName,
                errorText: _error,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            if (_hasInside)
              Text(l10n.categoryHasInside)
            else if (_main.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue: _parent,
                isExpanded: true,
                decoration: InputDecoration(labelText: l10n.categoryParent),
                items: [
                  DropdownMenuItem(value: null, child: Text(l10n.categoryMain)),
                  for (final c in _main)
                    DropdownMenuItem(value: c.id, child: CategoryLabel(c)),
                ],
                onChanged: _putIn,
              ),
            const SizedBox(height: 16),
            ColorPalette(
              selected: _color,
              onSelected: (c) => setState(() {
                _color = c ?? _color;
                _chosen = true;
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.save)),
      ],
    );
  }
}

/// Its colour and its name, in a list to choose from.
class CategoryLabel extends StatelessWidget {
  const CategoryLabel(this.category, {super.key, this.indent = false});

  final EventCategory category;

  /// Under the category it is in.
  final bool indent;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (indent && category.parentId != null) const SizedBox(width: 20),
      CircleAvatar(radius: 6, backgroundColor: Color(category.color)),
      const SizedBox(width: 8),
      Flexible(child: Text(category.name, overflow: TextOverflow.ellipsis)),
    ],
  );
}
