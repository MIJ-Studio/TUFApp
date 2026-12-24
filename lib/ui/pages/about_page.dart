import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/app_update.dart';
import '../../core/l10n.dart';
import '../widgets/app_icon.dart';
import '../widgets/setting_tiles.dart';
import '../widgets/update_button.dart';
import 'licenses_page.dart';

/// The app's version, links and licenses.
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => const AboutPage()));

  static const _repository = 'https://github.com/${AppUpdater.repository}';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    Widget link(IconData icon, String title, String detail, String url) => SettingTile(
      icon: icon,
      title: title,
      detail: Text(detail),
      onTap: () => app.openLink(url),
      control: const Icon(Icons.open_in_new),
    );

    return ListenableBuilder(
      listenable: app.updates,
      builder: (context, _) => TilePage(
        title: l10n.aboutApp,
        children: [
          const SizedBox(height: 16),
          const Center(child: AppIcon(size: 96)),
          const SizedBox(height: 16),
          Text('TUFApp', textAlign: TextAlign.center, style: theme.textTheme.headlineMediumEmphasized),
          if (app.updates.currentVersion case final version?)
            Text(
              l10n.appVersion(version),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: muted),
            ),
          TileGroup(
            tiles: [
              _UpdateTile(app: app),
              SettingTile(icon: Icons.person_outline, title: l10n.madeBy, detail: const Text('MAIJEUN')),
              _SystemTile(version: app.updates.currentVersion),
            ],
          ),
          TileGroup(
            title: l10n.links,
            tiles: [
              link(Icons.code, 'GitHub', AppUpdater.repository, _repository),
              link(Icons.bug_report_outlined, l10n.reportProblem, 'GitHub Issues', '$_repository/issues'),
              link(Icons.public, 'The Universal Forums', 'tuforums.com', 'https://tuforums.com'),
            ],
          ),
          TileGroup(
            title: l10n.licenses,
            tiles: [
              SettingTile(
                icon: Icons.balance,
                title: 'TUFApp',
                detail: const Text('GNU General Public License v3.0'),
                onTap: () => LicenseTextPage.openApp(context),
                control: const Icon(Icons.chevron_right),
              ),
              SettingTile(
                icon: Icons.description_outlined,
                title: l10n.openSourceLicenses,
                onTap: () => LicensesPage.open(context),
                control: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              l10n.notAffiliated,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// The way to [AboutPage], on top of the settings.
class AboutTile extends StatelessWidget {
  const AboutTile({super.key, required this.version});

  final String? version;

  @override
  Widget build(BuildContext context) => ListTile(
    // The text is only centered in tiles of the normal height, so the rest is padding.
    minTileHeight: SettingTile.height,
    contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 8, 24, 8),
    leading: const AppIcon(size: 56),
    title: Text(l10n.aboutApp),
    subtitle: version == null ? null : Text(l10n.appVersion(version!)),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => AboutPage.open(context),
  );
}

/// Looks for a newer version, or opens the one that was found.
class _UpdateTile extends StatelessWidget {
  const _UpdateTile({required this.app});

  final AppController app;

  Future<void> _check() async {
    await app.updates.check();
    if (app.updates.checkError case final error?) app.reportError(l10n.couldNotCheckForUpdates(error));
  }

  @override
  Widget build(BuildContext context) {
    final updates = app.updates;
    final release = updates.release;
    return SettingTile(
      icon: Icons.upgrade,
      title: l10n.appUpdate,
      detail: release != null
          ? Text(l10n.newVersion(release.version))
          : updates.isUpToDate
          ? Text(l10n.upToDate)
          : null,
      control: release != null
          ? FilledButton(onPressed: () => UpdateDialog.show(context), child: Text(l10n.update))
          : OutlinedButton(
              onPressed: updates.isChecking ? null : _check,
              child: updates.isChecking
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.checkForUpdates),
            ),
    );
  }
}

/// What the app runs on, to copy into a problem report.
class _SystemTile extends StatelessWidget {
  const _SystemTile({required this.version});

  final String? version;

  @override
  Widget build(BuildContext context) {
    // "Windows 11 Home" 10.0 (Build 26100)
    final system = Platform.operatingSystemVersion.replaceAll('"', '');
    final flutter = [
      if (FlutterVersion.version case final version?) 'Flutter $version',
      if (FlutterVersion.dartVersion case final version?) 'Dart $version',
    ].join(', ');
    return SettingTile(
      icon: Icons.computer,
      title: l10n.system,
      detail: Text(system, maxLines: 1, overflow: TextOverflow.ellipsis),
      control: OutlinedButton(
        onPressed: () {
          final lines = ['TUFApp ${version ?? ''}'.trim(), system, if (flutter.isNotEmpty) flutter];
          unawaited(Clipboard.setData(ClipboardData(text: lines.join('\n'))));
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.copied)));
        },
        child: Text(l10n.copy),
      ),
    );
  }
}
