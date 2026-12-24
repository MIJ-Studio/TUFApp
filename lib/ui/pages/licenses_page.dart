import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../widgets/setting_tiles.dart';

/// The bundled licenses by package.
Future<Map<String, List<LicenseEntry>>> _load() async {
  final packages = <String, List<LicenseEntry>>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final package in entry.packages) {
      (packages[package] ??= []).add(entry);
    }
  }
  return packages;
}

/// This app's name among the packages.
const _app = 'tufapp';

/// The software this app is made with. Each opens its license.
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => const LicensesPage()));

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

class _LicensesPageState extends State<LicensesPage> {
  late final _packages = _load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _packages,
    builder: (context, snapshot) {
      final packages = snapshot.data;
      final names = [...?packages?.keys.where((name) => name != _app)]
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return TilePage.builder(
        title: l10n.openSourceLicenses,
        loading: packages == null,
        itemCount: names.length,
        itemBuilder: (context, index) => GroupedTile(
          first: index == 0,
          last: index == names.length - 1,
          child: ListTile(
            title: Text(names[index]),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => LicenseTextPage._open(context, names[index], packages![names[index]]!),
          ),
        ),
      );
    },
  );
}

/// The license texts of one package.
class LicenseTextPage extends StatefulWidget {
  const LicenseTextPage._(this.title, this.entries);

  final String title;
  final Future<List<LicenseEntry>> entries;

  static Future<void> _open(BuildContext context, String title, List<LicenseEntry> entries) =>
      _push(context, title, SynchronousFuture(entries));

  /// The license of the app itself.
  static Future<void> openApp(BuildContext context) =>
      _push(context, 'TUFApp', _load().then((packages) => packages[_app] ?? const []));

  static Future<void> _push(BuildContext context, String title, Future<List<LicenseEntry>> entries) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (context) => LicenseTextPage._(title, entries)));

  @override
  State<LicenseTextPage> createState() => _LicenseTextPageState();
}

class _LicenseTextPageState extends State<LicenseTextPage> {
  /// null is a line between two licenses.
  late final Future<List<LicenseParagraph?>> _paragraphs = widget.entries.then(
    (entries) => [
      for (final (index, entry) in entries.indexed) ...[if (index > 0) null, ...entry.paragraphs],
    ],
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _paragraphs,
    builder: (context, snapshot) {
      final paragraphs = snapshot.data;
      return SelectionArea(
        child: TilePage.builder(
          title: widget.title,
          loading: paragraphs == null,
          itemCount: paragraphs?.length ?? 0,
          itemBuilder: (context, index) => switch (paragraphs![index]) {
            null => const Divider(height: 48),
            LicenseParagraph(:final text, indent: LicenseParagraph.centeredIndent) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleSmall),
            ),
            LicenseParagraph(:final text, :final indent) => Padding(
              padding: EdgeInsetsDirectional.only(start: 16.0 * indent, bottom: 12),
              child: Text(text),
            ),
          },
        ),
      );
    },
  );
}
