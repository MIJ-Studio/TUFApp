import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/folder_template.dart';
import '../../core/l10n.dart';
import '../pages/settings_page.dart';
import '../theme.dart';
import 'hover_tip.dart';
import 'select_menu.dart';
import 'setting_tiles.dart';
import 'smooth_scroll.dart';

/// First-run setup dialog shown once when no settings.json exists yet.
/// Lets new users pick their language, download folder, folder naming format and chart metadata option
/// before the library folder is created on disk.
class SetupDialog extends StatefulWidget {
  const SetupDialog({super.key, this.pickDirectory});

  /// Directory picker override for tests.
  final Future<String?> Function(String? initialDirectory)? pickDirectory;

  static Future<void> show(BuildContext context) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const SetupDialog(),
  );

  @override
  State<SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<SetupDialog> {
  static const _systemLanguage = '';

  late String _libraryPath;
  late String _template;
  late bool _fillChartMetadata;
  bool _initialized = false;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final app = AppScope.of(context);
    _libraryPath = app.library.settings?.libraryPath ?? app.library.rootPath;
    _template = app.levelFolderTemplate;
    _fillChartMetadata = app.fillChartMetadata;
  }

  Future<void> _pickFolder() async {
    if (_saving) return;
    final initial = _libraryPath.isNotEmpty && Directory(_libraryPath).existsSync() ? _libraryPath : null;
    final picked = widget.pickDirectory != null
        ? await widget.pickDirectory!(initial)
        : await getDirectoryPath(confirmButtonText: l10n.useThisFolder, initialDirectory: initial);
    if (picked != null && mounted) setState(() => _libraryPath = picked);
  }

  Future<void> _editTemplate() async {
    if (_saving) return;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => FolderTemplateDialog(template: _template, example: FolderTemplateDialog.defaultExample),
    );
    if (result != null && mounted) {
      setState(() => _template = result.trim().isEmpty ? LevelFolderTemplate.defaultTemplate : result);
    }
  }

  Future<void> _finish() async {
    if (_saving) return;
    final app = AppScope.of(context);
    setState(() => _saving = true);
    final ok = await app.completeSetup(
      libraryPath: _libraryPath,
      language: app.languageChoice,
      levelFolderTemplate: _template,
      fillChartMetadata: _fillChartMetadata,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);

    final tiles = <Widget>[
      SettingTile(
        icon: Icons.translate,
        title: l10n.language,
        control: SelectMenu<String>(
          width: 224,
          selected: app.languageChoice?.code ?? _systemLanguage,
          choices: [
            (_systemLanguage, l10n.systemLanguage(AppLanguage.system.nativeName)),
            for (final language in AppLanguage.values) (language.code, language.nativeName),
          ],
          onChanged: _saving ? (_) {} : (code) => app.setLanguage(AppLanguage.fromCode(code)),
        ),
      ),
      SettingTile(
        icon: Icons.folder_outlined,
        title: l10n.libraryFolder,
        detail: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            HoverTip.whenCut(
              message: _libraryPath,
              child: Text(
                _libraryPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurface),
              ),
            ),
            Text(l10n.welcomeSetupFolderHint, style: muted),
          ],
        ),
        control: OutlinedButton(onPressed: _saving ? null : _pickFolder, child: Text(l10n.change)),
      ),
      SettingTile(
        icon: Icons.drive_file_rename_outline,
        title: l10n.levelFolderName,
        detail: Text(
          l10n.folderNameExample(
            LevelFolderTemplate.format(
              _template,
              FolderTemplateDialog.pickMatching(_template, [
                FolderTemplateDialog.defaultExample,
                ...app.levels.levels,
                FolderTemplateDialog.teamExample,
              ]),
            ),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        control: OutlinedButton(onPressed: _saving ? null : _editTemplate, child: Text(l10n.change)),
      ),
      SwitchListTile(
        minTileHeight: SettingTile.height,
        contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 20),
        secondary: const Icon(Icons.auto_fix_high_outlined),
        title: Text(l10n.fillChartMetadata),
        subtitle: Text(l10n.fillChartMetadataHint),
        value: _fillChartMetadata,
        onChanged: _saving ? null : (value) => setState(() => _fillChartMetadata = value),
      ),
    ];

    return PopScope(
      canPop: false,
      child: AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 12, 16),
        content: SizedBox(
          width: 580,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 520),
            child: SmoothScrollView(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: 14,
                    children: [
                      ClipRRect(
                        borderRadius: Corners.small,
                        child: Image.asset('assets/app_icon.png', width: 40, height: 40),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2,
                          children: [
                            Text(l10n.welcomeSetupTitle, style: theme.textTheme.titleLargeEmphasized),
                            Text(l10n.welcomeSetupSubtitle, style: muted),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final (index, tile) in tiles.indexed)
                    GroupedTile(first: index == 0, last: index == tiles.length - 1, child: tile),
                ],
              ),
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: _saving ? null : _finish,
            child: _saving
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(l10n.getStarted),
          ),
        ],
      ),
    );
  }
}
