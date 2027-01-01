import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/folder_template.dart';
import '../../core/l10n.dart';
import '../../core/models/difficulty.dart';
import '../../core/models/level.dart';
import '../../core/models/search_models.dart';
import '../../core/tuf_api_client.dart';
import '../theme.dart';
import '../widgets/hover_tip.dart';
import '../widgets/select_menu.dart';
import '../widgets/setting_tiles.dart';
import '../widgets/smooth_scroll.dart';
import 'about_page.dart';

/// App settings: language, UI scale, where and how levels are saved.
/// Every change applies and is saved right away.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  /// Opens the folder name dialog, and its field for the format.
  static const folderTemplateButtonKey = ValueKey('folderTemplateButton');
  static const folderTemplateKey = ValueKey('folderTemplate');

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => const SettingsPage()));

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([app, app.library, app.updates]),
      builder: (context, _) => TilePage(
        title: l10n.settings,
        children: [
          TileGroup(tiles: [AboutTile(version: app.updates.currentVersion)]),
          TileGroup(
            title: l10n.settingsGeneral,
            tiles: [
              _LanguageSetting(app: app),
              _ZoomSetting(app: app),
              const _ShortcutsSetting(),
            ],
          ),
          TileGroup(
            title: l10n.settingsDownloads,
            tiles: [
              _LibraryFolderSetting(library: app.library),
              _FolderTemplateSetting(app: app),
              _FillChartSetting(app: app),
              _ApplyToDownloadedSetting(app: app),
            ],
          ),
        ],
      ),
    );
  }
}

/// Shared width for dropdown menus on the settings page so "시스템 언어 (한국어)" never clips.
const _settingsMenuWidth = 248.0;

class _LanguageSetting extends StatelessWidget {
  const _LanguageSetting({required this.app});

  final AppController app;

  /// Languages are chosen by code ('' = follow the system).
  static const _system = '';

  @override
  Widget build(BuildContext context) => SettingTile(
    icon: Icons.translate,
    title: l10n.language,
    control: SelectMenu<String>(
      width: _settingsMenuWidth,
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
  Widget build(BuildContext context) => SettingTile(
    icon: Icons.zoom_in,
    title: l10n.uiScale,
    detail: Text(l10n.uiScaleHint),
    control: SelectMenu<double>(
      width: _settingsMenuWidth,
      selected: app.zoom,
      choices: [for (final zoom in AppController.zoomLevels) (zoom, '${(zoom * 100).round()}%')],
      onChanged: app.setZoom,
    ),
  );
}

class _ShortcutsSetting extends StatelessWidget {
  const _ShortcutsSetting();

  @override
  Widget build(BuildContext context) => SettingTile(
    icon: Icons.keyboard_outlined,
    title: l10n.keyboardShortcuts,
    detail: Text(l10n.keyboardShortcutsHint),
    onTap: () => _ShortcutsDialog.show(context),
    control: const Icon(Icons.chevron_right),
  );
}

/// Lists the app's keyboard shortcuts grouped by general navigation and library management.
class _ShortcutsDialog extends StatelessWidget {
  const _ShortcutsDialog();

  static Future<void> show(BuildContext context) =>
      showDialog(context: context, builder: (context) => const _ShortcutsDialog());

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    Widget keyCap(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: Corners.extraSmall,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Text(label, style: theme.textTheme.labelMedium),
    );

    Widget row(String description, List<String> keys) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        spacing: 16,
        children: [
          Expanded(child: Text(description, style: theme.textTheme.bodyMedium)),
          Wrap(spacing: 6, runSpacing: 4, alignment: WrapAlignment.end, children: [for (final key in keys) keyCap(key)]),
        ],
      ),
    );

    Widget section(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmallEmphasized?.copyWith(color: colors.primary)),
        const SizedBox(height: 6),
        ...rows,
      ],
    );

    return AlertDialog(
      title: Text(l10n.keyboardShortcuts),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 8, 24),
      content: SizedBox(
        width: 536,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 600),
          child: SmoothScrollView(
            padding: const EdgeInsets.only(right: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                section(l10n.shortcutsNavigation, [
                  row(l10n.shortcutBackForward, const ['Alt + ← / →']),
                  row(l10n.shortcutSwitchTabs, const ['Ctrl + 1–6', 'Ctrl + Tab']),
                  row(l10n.shortcutFocusSearch, const ['Ctrl + F', 'Ctrl + K']),
                  row(l10n.refresh, const ['F5', 'Ctrl + R']),
                  row(l10n.shortcutZoom, const ['Ctrl + + / - / 0', 'Ctrl + Wheel']),
                  row(l10n.shortcutScroll, const ['Space', 'PgUp / PgDn', 'Home / End']),
                  row(l10n.shortcutLeaveOrClear, const ['Esc']),
                ]),
                section(l10n.library, [
                  row(l10n.shortcutSelectItems, const ['↑ / ↓', 'Shift + Click']),
                  row(l10n.shortcutOpenOrUp, const ['Enter', 'Backspace']),
                  row(l10n.selectAllItems, const ['Ctrl + A']),
                  row(l10n.shortcutRenameOrDelete, const ['F2', 'Delete']),
                ]),
              ],
            ),
          ),
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.close))],
    );
  }
}

class _LibraryFolderSetting extends StatelessWidget {
  const _LibraryFolderSetting({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) => SettingTile(
    icon: Icons.folder_outlined,
    title: l10n.libraryFolder,
    detail: HoverTip.whenCut(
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
  Level _example = FolderTemplateDialog.defaultExample;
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
      final level = await api.getLevel(FolderTemplateDialog.defaultExample.id);
      if (mounted) setState(() => _example = level);
    } on TufApiException {
      // The saved copy is a fine example.
    }
  }

  Future<void> _edit() async {
    final template = await showDialog<String>(
      context: context,
      builder: (context) => FolderTemplateDialog(template: widget.app.levelFolderTemplate, example: _example),
    );
    if (template != null) await widget.app.setLevelFolderTemplate(template);
  }

  @override
  Widget build(BuildContext context) {
    final template = widget.app.levelFolderTemplate;
    final preview = FolderTemplateDialog.pickMatching(template, [
      _example,
      ...widget.app.levels.levels,
      FolderTemplateDialog.teamExample,
    ]);
    return SettingTile(
      icon: Icons.drive_file_rename_outline,
      title: l10n.levelFolderName,
      detail: Text(
        l10n.folderNameExample(LevelFolderTemplate.format(template, preview)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      control: OutlinedButton(key: SettingsPage.folderTemplateButtonKey, onPressed: _edit, child: Text(l10n.change)),
    );
  }
}

/// Edits the folder name format, with a button per tag and a live example. Returns the new format, or null.
class FolderTemplateDialog extends StatefulWidget {
  const FolderTemplateDialog({super.key, required this.template, required this.example});

  /// TUF level #1, used as a real-looking example until (or without) fetching from the server.
  static const defaultExample = Level(
    id: 1,
    song: 'multi_arm',
    artist: 'Frums',
    credits: [LevelCredit(role: 'charter', creatorName: 'Zagon')],
    difficulty: Difficulty(id: 45, name: 'U5', type: 'PGU'),
    bpm: 110,
    tilecount: 4830,
  );

  /// Real TUF level with a team and VFXer, used as a fallback preview when the template uses {team} or {vfxer}.
  static const teamExample = Level(
    id: 11753,
    song: 'Once Forgotten, Nothing Remains ~Chronos~',
    artist: 'Raphiiel',
    team: 'Team ASTRA',
    credits: [
      LevelCredit(role: 'charter', creatorName: 'Reiz'),
      LevelCredit(role: 'vfxer', creatorName: 'Aki'),
    ],
    difficulty: Difficulty(id: 64, name: 'U15', type: 'PGU'),
    bpm: 113.5,
    tilecount: 12911,
  );

  /// Key for the random-example shuffle button.
  static const shuffleExampleKey = ValueKey('folderTemplateShuffleExample');

  /// Returns the first level in [candidates] that satisfies every tag in [template], or [candidates.first].
  static Level pickMatching(String template, List<Level> candidates) =>
      candidates.firstWhere((level) => LevelFolderTemplate.matchesExample(template, level), orElse: () => candidates.first);

  final String template;
  final Level example;

  @override
  State<FolderTemplateDialog> createState() => _FolderTemplateDialogState();
}

class _FolderTemplateDialogState extends State<FolderTemplateDialog> {
  static final _random = Random();

  late final _text = TextEditingController(text: widget.template);
  final _focus = FocusNode();
  final List<Level> _pool = [];
  late Level _example = widget.example;
  bool _initialized = false;
  bool _fetchingPool = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_ensureMatchingExample);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final app = AppScope.of(context);
    _addToPool([widget.example, ...app.levels.levels, FolderTemplateDialog.teamExample]);
    _ensureMatchingExample(notify: false);
    // Fetch a random sample in the background so shuffling and tag previews have plenty of real levels.
    if (_pool.length < 15) unawaited(_fetchRandomPool(app));
  }

  @override
  void dispose() {
    _text.removeListener(_ensureMatchingExample);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _addToPool(Iterable<Level> levels) {
    final seen = {for (final level in _pool) level.id};
    for (final level in levels) {
      if (seen.add(level.id)) _pool.add(level);
    }
  }

  Future<void> _fetchRandomPool(AppController app) async {
    if (_fetchingPool) return;
    _fetchingPool = true;
    try {
      final result = await app.api.searchLevels(
        LevelSearchQuery(sort: const LevelSort(LevelSortKey.random), limit: 30, seed: _random.nextInt(1 << 30)),
      );
      if (!mounted) return;
      _addToPool(result.results);
      _ensureMatchingExample();
    } on Object {
      // Built-in and already-loaded levels remain available.
    } finally {
      _fetchingPool = false;
    }
  }

  List<Level> _matchingCandidates(String template) => [
    for (final level in _pool)
      if (LevelFolderTemplate.matchesExample(template, level)) level,
  ];

  /// Keeps the current example while it satisfies every tag in the template; otherwise switches to a random match.
  void _ensureMatchingExample({bool notify = true}) {
    final template = _text.text;
    if (LevelFolderTemplate.matchesExample(template, _example)) return;
    final matches = _matchingCandidates(template);
    if (matches.isEmpty) return;
    final next = matches[_random.nextInt(matches.length)];
    if (next.id == _example.id) return;
    if (notify && mounted) {
      setState(() => _example = next);
    } else {
      _example = next;
    }
  }

  /// Picks another random level that satisfies every tag in the current template.
  void _shuffleExample() {
    final template = _text.text;
    final matches = _matchingCandidates(template);
    final others = [
      for (final level in matches)
        if (level.id != _example.id) level,
    ];
    if (others.isNotEmpty) {
      setState(() => _example = others[_random.nextInt(others.length)]);
    } else if (!_fetchingPool) {
      unawaited(_fetchRandomPool(AppScope.of(context)));
    }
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
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: Text(l10n.folderNameExample(LevelFolderTemplate.format(template, _example)))),
                    IconButton(
                      key: FolderTemplateDialog.shuffleExampleKey,
                      tooltip: l10n.anotherExample,
                      visualDensity: VisualDensity.compact,
                      onPressed: _shuffleExample,
                      icon: const Icon(Icons.shuffle, size: 18),
                    ),
                  ],
                ),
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
    minTileHeight: SettingTile.height,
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
    return SettingTile(
      icon: Icons.drive_file_move_outline,
      title: l10n.applyToDownloaded,
      detail: progress == null
          ? null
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
