import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/folder_template.dart';
import '../../core/l10n.dart';
import '../../core/models/difficulty.dart';
import '../../core/models/level.dart';
import '../../core/tuf_api_client.dart';
import '../app_shortcuts.dart';
import '../theme.dart';
import '../widgets/hover_tip.dart';
import '../widgets/smooth_scroll.dart';

/// App settings: language, UI scale, where and how levels are saved.
/// Every change applies and is saved right away.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  /// Opens the folder name dialog, and its field for the format.
  static const folderTemplateButtonKey = ValueKey('folderTemplateButton');
  static const folderTemplateKey = ValueKey('folderTemplate');

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => const SettingsPage()));

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _maxWidth = 720.0;

  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, searchable: false),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(l10n.settings),
        ),
        body: SmoothScrollbar(
          controller: _scroll,
          builder: (context, behavior) => ScrollConfiguration(
            behavior: behavior,
            child: ListenableBuilder(
              listenable: Listenable.merge([app, app.library]),
              builder: (context, _) => ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
                children: [
                  for (final group in [
                    _Group(
                      title: l10n.settingsGeneral,
                      settings: [
                        _LanguageSetting(app: app),
                        _ZoomSetting(app: app),
                      ],
                    ),
                    _Group(
                      title: l10n.settingsDownloads,
                      settings: [
                        _LibraryFolderSetting(library: app.library),
                        _FolderTemplateSetting(app: app),
                        _FillChartSetting(app: app),
                        _ApplyToDownloadedSetting(app: app),
                      ],
                    ),
                  ])
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: _maxWidth),
                        child: group,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled group of settings, one connected tile each (the grouped list of Material 3 Expressive).
class _Group extends StatelessWidget {
  const _Group({required this.title, required this.settings});

  final String title;
  final List<Widget> settings;

  static const _outer = Radius.circular(16);
  static const _inner = Radius.circular(4);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
          child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
        ),
        for (final (index, setting) in settings.indexed)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 2),
            child: Material(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.vertical(
                top: index == 0 ? _outer : _inner,
                bottom: index == settings.length - 1 ? _outer : _inner,
              ),
              clipBehavior: Clip.antiAlias,
              child: setting,
            ),
          ),
      ],
    );
  }
}

/// What a setting is, its current value or a short explanation in one line, and the control that changes it.
class _Setting extends StatelessWidget {
  const _Setting({required this.icon, required this.title, this.detail, required this.control});

  /// Every tile is this high, with or without a [detail].
  static const height = 72.0;

  final IconData icon;
  final String title;
  final Widget? detail;
  final Widget control;

  @override
  Widget build(BuildContext context) =>
      ListTile(minTileHeight: height, leading: Icon(icon), title: Text(title), subtitle: detail, trailing: control);
}

/// The dropdown of a setting: filled instead of outlined, since it already sits in a tile.
class _Choice<T> extends StatelessWidget {
  const _Choice({super.key, required this.selected, required this.choices, required this.onChanged});

  final T selected;
  final List<(T, String)> choices;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownMenu<T>(
    initialSelection: selected,
    width: 200,
    menuHeight: 420,
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      isDense: true,
      constraints: const BoxConstraints.tightFor(height: 40),
      // Puts the text right above the texts of the open menu.
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      border: const OutlineInputBorder(borderRadius: Corners.medium, borderSide: BorderSide.none),
    ),
    onSelected: (value) {
      if (value != null) onChanged(value);
    },
    dropdownMenuEntries: [for (final (value, label) in choices) DropdownMenuEntry(value: value, label: label)],
  );
}

class _LanguageSetting extends StatelessWidget {
  const _LanguageSetting({required this.app});

  final AppController app;

  /// The menu needs a non-null value for "follow the system", so languages are chosen by code ('' = system).
  static const _system = '';

  @override
  Widget build(BuildContext context) => _Setting(
    icon: Icons.translate,
    title: l10n.language,
    control: _Choice<String>(
      // The labels change with the language, so the menu is recreated with it.
      key: ValueKey(appLanguage),
      selected: app.languageChoice?.code ?? _system,
      choices: [
        (_system, l10n.systemLanguage(AppLanguage.system.nativeName)),
        for (final language in AppLanguage.values) (language.code, language.nativeName),
      ],
      onChanged: (code) => app.setLanguage(AppLanguage.fromCode(code)),
    ),
  );
}

class _ZoomSetting extends StatelessWidget {
  const _ZoomSetting({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) => _Setting(
    icon: Icons.zoom_in,
    title: l10n.uiScale,
    detail: Text(l10n.uiScaleHint),
    control: _Choice<double>(
      // Shortcuts change the zoom too, so the menu follows it.
      key: ValueKey((app.zoom, appLanguage)),
      selected: app.zoom,
      choices: [for (final zoom in AppController.zoomLevels) (zoom, '${(zoom * 100).round()}%')],
      onChanged: app.setZoom,
    ),
  );
}

class _LibraryFolderSetting extends StatelessWidget {
  const _LibraryFolderSetting({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) => _Setting(
    icon: Icons.folder_outlined,
    title: l10n.libraryFolder,
    detail: HoverTip(
      message: library.rootPath,
      child: Text(library.rootPath, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
    control: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        IconButton(
          tooltip: l10n.openInExplorer,
          onPressed: library.rootPath.isEmpty ? null : library.openFolderPath,
          icon: const Icon(Icons.open_in_new),
        ),
        OutlinedButton(onPressed: library.changeFolder, child: Text(l10n.change)),
      ],
    ),
  );
}

/// How new downloads name their folder, shown as an example; the format is edited in a dialog.
class _FolderTemplateSetting extends StatefulWidget {
  const _FolderTemplateSetting({required this.app});

  final AppController app;

  @override
  State<_FolderTemplateSetting> createState() => _FolderTemplateSettingState();
}

class _FolderTemplateSettingState extends State<_FolderTemplateSetting> {
  /// TUF level #1, the example the template is shown with. Real data reads better than placeholders.
  /// This copy is shown until (or if never) the current data arrives from TUF.
  static const _levelOne = Level(
    id: 1,
    song: 'multi_arm',
    artist: 'Frums',
    credits: [LevelCredit(role: 'charter', creatorName: 'Zagon')],
    difficulty: Difficulty(id: 45, name: 'U5', type: 'PGU'),
    bpm: 110,
    tilecount: 4830,
  );

  Level _example = _levelOne;
  bool _fetched = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope can't be read in initState. Fetch only once.
    if (_fetched) return;
    _fetched = true;
    _fetchExample(AppScope.of(context).api);
  }

  Future<void> _fetchExample(TufApiClient api) async {
    try {
      final level = await api.getLevel(_levelOne.id);
      if (mounted) setState(() => _example = level);
    } on TufApiException {
      // The saved copy is a fine example.
    }
  }

  Future<void> _edit() async {
    final template = await showDialog<String>(
      context: context,
      builder: (context) => _FolderTemplateDialog(template: widget.app.levelFolderTemplate, example: _example),
    );
    if (template != null) await widget.app.setLevelFolderTemplate(template);
  }

  @override
  Widget build(BuildContext context) => _Setting(
    icon: Icons.drive_file_rename_outline,
    title: l10n.levelFolderName,
    detail: Text(
      l10n.folderNameExample(LevelFolderTemplate.format(widget.app.levelFolderTemplate, _example)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    control: OutlinedButton(key: SettingsPage.folderTemplateButtonKey, onPressed: _edit, child: Text(l10n.change)),
  );
}

/// Edits the folder name format, with a button per tag and a live example. Returns the new format, or null.
class _FolderTemplateDialog extends StatefulWidget {
  const _FolderTemplateDialog({required this.template, required this.example});

  final String template;
  final Level example;

  @override
  State<_FolderTemplateDialog> createState() => _FolderTemplateDialogState();
}

class _FolderTemplateDialogState extends State<_FolderTemplateDialog> {
  late final _text = TextEditingController(text: widget.template);
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Puts the tag where the cursor is (replacing a selection), or at the end.
  void _insert(FolderTag tag) {
    final value = _text.value;
    final selection = value.selection.isValid ? value.selection : TextSelection.collapsed(offset: value.text.length);
    final text = value.text.replaceRange(selection.start, selection.end, tag.token);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: selection.start + tag.token.length),
    );
    _focus.requestFocus();
  }

  void _save() => Navigator.of(context).pop(_text.text);

  static String _label(FolderTag tag) => switch (tag) {
    FolderTag.id => l10n.folderTagId,
    FolderTag.song => l10n.folderTagSong,
    FolderTag.artist => l10n.folderTagArtist,
    FolderTag.creator => l10n.creator,
    FolderTag.charter => l10n.charters,
    FolderTag.vfxer => l10n.vfx,
    FolderTag.team => l10n.team,
    FolderTag.difficulty => l10n.difficulty,
    FolderTag.bpm => l10n.levelSortBpm,
    FolderTag.tiles => l10n.tileCount,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return AlertDialog(
      title: Text(l10n.levelFolderName),
      content: SizedBox(
        width: 520,
        child: ListenableBuilder(
          listenable: _text,
          builder: (context, _) {
            final template = _text.text;
            final unknown = LevelFolderTemplate.unknownTags(template);
            final hasId = template.trim().isEmpty || template.toLowerCase().contains(FolderTag.id.token);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                TextField(
                  key: SettingsPage.folderTemplateKey,
                  controller: _text,
                  focusNode: _focus,
                  autofocus: true,
                  onSubmitted: (_) => _save(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: LevelFolderTemplate.defaultTemplate,
                    errorText: unknown.isEmpty ? null : l10n.unknownFolderTags(unknown.join(', ')),
                    suffixIcon: template == LevelFolderTemplate.defaultTemplate
                        ? null
                        : IconButton(
                            tooltip: l10n.resetToDefault,
                            onPressed: () => _text.text = LevelFolderTemplate.defaultTemplate,
                            icon: const Icon(Icons.restart_alt),
                          ),
                  ),
                ),
                Text(l10n.folderNameExample(LevelFolderTemplate.format(template, widget.example))),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tag in FolderTag.values)
                      ActionChip(
                        // The dialog's own color; the default is the darker page color.
                        backgroundColor: theme.colorScheme.surfaceContainerHigh,
                        label: Text(_label(tag)),
                        tooltip: tag.token,
                        onPressed: () => _insert(tag),
                      ),
                  ],
                ),
                Text(
                  [l10n.levelFolderNameHint, if (!hasId) l10n.folderNameWithoutId(FolderTag.id.token)].join('\n'),
                  style: muted,
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(onPressed: _save, child: Text(l10n.apply)),
      ],
    );
  }
}

/// Whether downloads write TUF's info into level files.
class _FillChartSetting extends StatelessWidget {
  const _FillChartSetting({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    minTileHeight: _Setting.height,
    // A switch has 4 px of its own around it; this lines it up with the buttons of the other tiles.
    contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 20),
    secondary: const Icon(Icons.auto_fix_high_outlined),
    title: Text(l10n.fillChartMetadata),
    subtitle: Text(l10n.fillChartMetadataHint),
    value: app.fillChartMetadata,
    onChanged: app.setFillChartMetadata,
  );
}

/// The settings page covers the app bar's status text, so results are shown here too.
void _showResult(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

/// Applies the settings above (folder name format, and filling in level info when it is on) to levels already
/// downloaded, after showing what will change.
class _ApplyToDownloadedSetting extends StatefulWidget {
  const _ApplyToDownloadedSetting({required this.app});

  final AppController app;

  @override
  State<_ApplyToDownloadedSetting> createState() => _ApplyToDownloadedSettingState();
}

class _ApplyToDownloadedSettingState extends State<_ApplyToDownloadedSetting> {
  bool _running = false;

  Future<void> _run() async {
    setState(() => _running = true);
    try {
      await _apply();
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _apply() async {
    final app = widget.app;
    final fill = app.fillChartMetadata;
    final plan = await app.library.planApply(app.levelFolderTemplate);
    // Why it couldn't run was reported already.
    if (plan == null || !mounted) return;
    if (plan.renames.isEmpty && !fill) {
      _showResult(context, l10n.noFoldersToRename);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) =>
          _ApplyPreviewDialog(renames: plan.renames, fillCount: fill ? app.library.installedCount : null),
    );
    if (confirmed != true || !mounted) return;
    await app.library.apply(plan, fill: fill);
    if (mounted) _showResult(context, app.status);
  }

  @override
  Widget build(BuildContext context) {
    final library = widget.app.library;
    final progress = _running ? library.maintenanceProgress : null;
    return _Setting(
      icon: Icons.drive_file_move_outline,
      title: l10n.applyToDownloaded,
      detail: progress == null
          ? Text(l10n.applyToDownloadedHint)
          : Row(
              spacing: 8,
              children: [
                const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                Flexible(child: Text(progress, maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
            ),
      control: OutlinedButton(
        onPressed: library.isMaintaining || _running || library.installedCount == 0 ? null : _run,
        child: Text(l10n.apply),
      ),
    );
  }
}

/// Everything applying will do, before anything is touched: each folder rename (current → new), and the level
/// files that will be filled in when that setting is on ([fillCount] files, null when off).
class _ApplyPreviewDialog extends StatelessWidget {
  const _ApplyPreviewDialog({required this.renames, required this.fillCount});

  final List<FolderRename> renames;
  final int? fillCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final heading = theme.textTheme.titleSmall;
    return AlertDialog(
      title: Text(l10n.applyToDownloadedTitle),
      content: SizedBox(
        width: 640,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (fillCount case final count?) ...[
              Text(l10n.fillChartMetadata, style: heading),
              Text(l10n.fillChartsNote(count)),
            ],
            if (renames.isNotEmpty) ...[
              Text(l10n.renameFoldersHeading(renames.length), style: heading),
              Text(l10n.renameFoldersNote),
              Flexible(
                child: _PreviewList(
                  plans: renames,
                  itemBuilder: (plan) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(plan.from, style: muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                        Row(
                          spacing: 4,
                          children: [
                            Icon(Icons.subdirectory_arrow_right, size: 16, color: theme.colorScheme.primary),
                            Expanded(child: Text(plan.to, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.apply)),
      ],
    );
  }
}

/// A scrolling list inside the dialog, with the app's scrollbar (desktop scrollbars need their own controller).
class _PreviewList extends StatefulWidget {
  const _PreviewList({required this.plans, required this.itemBuilder});

  final List<FolderRename> plans;
  final Widget Function(FolderRename plan) itemBuilder;

  @override
  State<_PreviewList> createState() => _PreviewListState();
}

class _PreviewListState extends State<_PreviewList> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SmoothScrollbar(
    controller: _scroll,
    builder: (context, behavior) => ScrollConfiguration(
      behavior: behavior,
      child: ListView.builder(
        controller: _scroll,
        shrinkWrap: true,
        itemCount: widget.plans.length,
        itemBuilder: (context, index) => widget.itemBuilder(widget.plans[index]),
      ),
    ),
  );
}
