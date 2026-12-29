part of 'library_page.dart';

// ───────────────────────── Menus ─────────────────────────

/// Actions for [entry], or for the whole selection when it is one of several selected entries.
List<ContextMenuEntry> _entryMenu(BuildContext context, LibraryController library, LibraryEntry entry) {
  final selected = library.selectedEntries;
  final many = selected.length > 1 && library.selection.contains(entry.relativePath);
  final targets = many ? selected : [entry];
  final updates = library.updatesOf(targets).where((level) => library.installs.jobFor(level.id) == null).toList();
  final jobs = [
    for (final target in targets)
      if (target is LevelEntry) ?library.installs.jobFor(target.level.levelId),
  ];

  return [
    if (many) ContextMenuTitle(l10n.selected(targets.length)),
    if (!many && entry is FolderEntry)
      ContextMenuAction(
        icon: Icons.folder_open,
        label: l10n.open,
        shortcut: 'Enter',
        onSelected: () => library.openPath(entry.relativePath),
      ),
    if (!many && entry is LevelEntry)
      ContextMenuAction(
        icon: Icons.info_outline,
        label: l10n.viewLevelInfo,
        onSelected: () => ProfileNavigation.openLevel(context, entry.level.levelId),
      ),
    if (!many)
      ContextMenuAction(
        icon: Icons.open_in_new,
        label: l10n.openInExplorer,
        shortcut: entry is FolderEntry ? null : 'Enter',
        onSelected: () => library.openFolderPath(entry.relativePath),
      ),
    if (updates.isNotEmpty)
      ContextMenuAction(
        icon: Icons.update,
        label: !many && entry is LevelEntry ? l10n.update : l10n.updateCount(updates.length),
        onSelected: () => library.update(updates),
      ),
    if (jobs.isNotEmpty)
      ContextMenuAction(
        icon: Icons.close,
        label: l10n.cancelDownload,
        onSelected: () {
          for (final job in jobs) {
            job.cancel();
          }
        },
      ),
    if (!many) ...[
      const ContextMenuDivider(),
      ContextMenuAction(
        icon: Icons.drive_file_rename_outline,
        label: l10n.rename,
        shortcut: 'F2',
        onSelected: () => _rename(context, library, entry),
      ),
    ],
    ContextMenuAction(
      icon: Icons.drive_file_move_outline,
      label: l10n.moveToFolder,
      onSelected: () => _moveMany(context, library, targets),
    ),
    const ContextMenuDivider(),
    ContextMenuAction(
      icon: Icons.delete_outline,
      label: l10n.delete,
      shortcut: 'Delete',
      destructive: true,
      onSelected: () => _deleteMany(context, library, targets),
    ),
  ];
}

/// Actions for the folder being viewed (right-clicking empty space).
List<ContextMenuEntry> _folderMenu(BuildContext context, LibraryController library) => [
  ContextMenuAction(
    icon: Icons.create_new_folder_outlined,
    label: l10n.newFolder,
    onSelected: () => _createFolder(context, library),
  ),
  if (library.entries.isNotEmpty)
    ContextMenuAction(
      icon: Icons.select_all,
      label: l10n.selectAllItems,
      shortcut: 'Ctrl+A',
      onSelected: library.selectAll,
    ),
  const ContextMenuDivider(),
  ContextMenuAction(icon: Icons.open_in_new, label: l10n.openInExplorer, onSelected: library.openFolderPath),
  ContextMenuAction(
    icon: Icons.refresh,
    label: l10n.refreshLibrary,
    shortcut: 'F5',
    onSelected: library.refreshContents,
  ),
];

// ───────────────────────── Dialogs ─────────────────────────

Future<void> _createFolder(BuildContext context, LibraryController library) async {
  final name = await _askName(context, title: l10n.newFolder, label: l10n.folderName, confirm: l10n.create);
  if (name != null) await library.createFolder(name);
}

Future<void> _rename(BuildContext context, LibraryController library, LibraryEntry entry) async {
  final name = await _askName(
    context,
    title: l10n.rename,
    label: l10n.newName,
    confirm: l10n.renameConfirm,
    initial: entry.name,
  );
  if (name != null) await library.renameEntry(entry, name);
}

Future<void> _moveMany(BuildContext context, LibraryController library, List<LibraryEntry> entries) async {
  if (entries.isEmpty) return;

  final target = await showDialog<String>(
    context: context,
    builder: (context) => _MoveDialog(entries: entries, library: library),
  );
  if (target != null) await library.moveEntries(entries, target);
}

Future<void> _deleteMany(BuildContext context, LibraryController library, List<LibraryEntry> entries) async {
  if (entries.isEmpty) return;
  final title = entries.length == 1 ? l10n.deleteNamed(entries.single.name) : l10n.deleteItems(entries.length);
  final levelsInside = entries.whereType<FolderEntry>().fold(0, (sum, folder) => sum + folder.levelCount);
  final message = levelsInside > 0 ? l10n.thisDeletesItFrom(levelsInside) : l10n.thisDeletesItFromDisk;
  if (await confirmDelete(context, title: title, message: message)) await library.deleteEntries(entries);
}

Future<String?> _askName(
  BuildContext context, {
  required String title,
  required String label,
  required String confirm,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) => _NameDialog(title: title, label: label, confirm: confirm, initial: initial),
);

/// Dialog asking for a name. The text field is still used during the closing animation,
/// so its controller is disposed only when the dialog is gone (State.dispose).
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.label, required this.confirm, required this.initial});

  final String title;
  final String label;
  final String confirm;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (value.isNotEmpty) Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: widget.label),
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
      FilledButton(onPressed: _submit, child: Text(widget.confirm)),
    ],
  );
}

/// Picks a target folder by browsing into it. The moved folder and its subfolders can't be entered.
class _MoveDialog extends StatefulWidget {
  const _MoveDialog({required this.entries, required this.library});

  final List<LibraryEntry> entries;
  final LibraryController library;

  @override
  State<_MoveDialog> createState() => _MoveDialogState();
}

class _MoveDialogState extends State<_MoveDialog> {
  final _scroll = SmoothScrollController();
  String _path = '';
  FolderContents? _contents;

  @override
  void initState() {
    super.initState();
    _path = _parentOf(widget.entries.first.relativePath);
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  static String _parentOf(String path) {
    final index = path.lastIndexOf('/');
    return index < 0 ? '' : path.substring(0, index);
  }

  Future<void> _load() async {
    final contents = await widget.library.browse(_path);
    if (mounted) setState(() => _contents = contents);
  }

  void _enter(String path) {
    setState(() {
      _path = path;
      _contents = null;
    });
    _load();
  }

  bool _isSelfOrInside(String path) =>
      widget.entries.any((entry) => path == entry.relativePath || path.startsWith('${entry.relativePath}/'));

  bool get _canMoveHere =>
      !_isSelfOrInside(_path) && widget.entries.any((entry) => _parentOf(entry.relativePath) != _path);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contents = _contents;
    final title = widget.entries.length == 1
        ? l10n.moveNamed(widget.entries.single.name)
        : l10n.moveItems(widget.entries.length);

    final crumbs = <(String, String)>[(l10n.root, '')];
    var walked = '';
    for (final part in _path.split('/').where((part) => part.isNotEmpty)) {
      walked = walked.isEmpty ? part : '$walked/$part';
      crumbs.add((part, walked));
    }

    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 460,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 32,
              child: SlideOverflow(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, crumb) in crumbs.indexed) ...[
                      if (index > 0) Icon(Icons.chevron_right, size: 16, color: theme.colorScheme.onSurfaceVariant),
                      TextButton(
                        onPressed: index == crumbs.length - 1 ? null : () => _enter(crumb.$2),
                        style: TextButton.styleFrom(
                          minimumSize: Size.zero,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          disabledForegroundColor: theme.colorScheme.onSurface,
                        ),
                        child: Text(crumb.$1, maxLines: 1, softWrap: false),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: switch (contents) {
                null => const Center(child: LoadingIndicator()),
                FolderContents(folders: []) => Center(
                  child: Text(
                    l10n.noSubfolders,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                final value => SmoothScrollbar(
                  controller: _scroll,
                  builder: (context, behavior) => ScrollConfiguration(
                    behavior: behavior,
                    child: ListView(
                      controller: _scroll,
                      children: [
                        for (final folder in value.folders)
                          ListTile(
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(folder.name),
                            enabled: !_isSelfOrInside(folder.relativePath),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _enter(folder.relativePath),
                          ),
                      ],
                    ),
                  ),
                ),
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: _canMoveHere ? () => Navigator.of(context).pop(_path) : null,
          child: Text(_path.isEmpty ? l10n.moveToRoot : l10n.moveHere),
        ),
      ],
    );
  }
}

class _EmptyFolder extends StatelessWidget {
  const _EmptyFolder({required this.atRoot, required this.onBrowse, required this.onCreateFolder});

  final bool atRoot;
  final VoidCallback onBrowse;
  final VoidCallback onCreateFolder;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(40),
      child: Center(
        child: EmptyState(
          icon: Icon(atRoot ? Icons.download_outlined : Icons.folder_open_outlined),
          title: atRoot ? l10n.noDownloadedLevelsYet : l10n.thisFolderIsEmpty,
          action: atRoot
              ? FilledButton(onPressed: onBrowse, child: Text(l10n.browseLevels))
              : OutlinedButton.icon(
                  onPressed: onCreateFolder,
                  icon: const Icon(Icons.create_new_folder_outlined),
                  label: Text(l10n.newFolder),
                ),
        ),
      ),
    ),
  );
}
