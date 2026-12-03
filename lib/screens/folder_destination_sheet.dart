import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/library_folder.dart';
import '../widgets/sheet_scaffold.dart';

class FolderDestinationSheet extends StatefulWidget {
  const FolderDestinationSheet({
    super.key,
    required this.title,
    required this.folders,
    this.currentFolder,
  });

  final String title;
  final List<LibraryFolder> folders;
  final ({String? id})? currentFolder;

  @override
  State<FolderDestinationSheet> createState() => _FolderDestinationSheetState();
}

class _FolderDestinationSheetState extends State<FolderDestinationSheet> {
  final _children = <String?, List<LibraryFolder>>{};
  final _expanded = <String>{};

  @override
  void initState() {
    super.initState();
    final byId = {for (final folder in widget.folders) folder.id: folder};
    for (final folder in widget.folders) {
      final parent = byId[folder.parentId]?.id;
      (_children[parent] ??= []).add(folder);
    }
    var ancestor = byId[widget.currentFolder?.id]?.parentId;
    while (ancestor != null && _expanded.add(ancestor)) {
      ancestor = byId[ancestor]?.parentId;
    }
  }

  Iterable<({LibraryFolder folder, int depth})> _visibleFolders(
    String? parent,
    int depth,
  ) sync* {
    for (final folder in _children[parent] ?? const <LibraryFolder>[]) {
      yield (folder: folder, depth: depth);
      if (_expanded.contains(folder.id)) {
        yield* _visibleFolders(folder.id, depth + 1);
      }
    }
  }

  void _choose(String? id) => Navigator.pop(context, (folderId: id));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final rows = _visibleFolders(null, 0).toList(growable: false);
    return SheetScaffold.list(
      title: widget.title,
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          final current = widget.currentFolder == (id: null);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.home_rounded),
            title: Text(l10n.root),
            selected: current,
            trailing: current ? const Icon(Icons.check_rounded) : null,
            onTap: () => _choose(null),
          );
        }
        final (:folder, :depth) = rows[index - 1];
        final current = widget.currentFolder == (id: folder.id);
        final expanded = _expanded.contains(folder.id);
        return ListTile(
          key: ValueKey(folder.id),
          contentPadding: EdgeInsetsDirectional.only(
            start: depth.clamp(0, 4) * 18.0,
          ),
          leading: Icon(
            depth == 0
                ? expanded
                      ? Icons.folder_open_rounded
                      : Icons.folder_rounded
                : Icons.subdirectory_arrow_right_rounded,
            color: depth == 0 ? scheme.primary : scheme.onSurfaceVariant,
          ),
          title: Text(folder.name),
          selected: current,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (current) const Icon(Icons.check_rounded),
              if (_children.containsKey(folder.id))
                IconButton(
                  tooltip: expanded
                      ? l10n.collapseFolder(folder.name)
                      : l10n.expandFolder(folder.name),
                  onPressed: () => setState(() {
                    if (!_expanded.remove(folder.id)) _expanded.add(folder.id);
                  }),
                  icon: Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                ),
            ],
          ),
          onTap: () => _choose(folder.id),
        );
      },
    );
  }
}
