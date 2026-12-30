import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app/controllers.dart';
import 'core/frame_log.dart';
import 'core/l10n.dart';
import 'core/level_manager.dart';
import 'ui/app_shell.dart';
import 'ui/app_shortcuts.dart';
import 'ui/taskbar_progress.dart';
import 'ui/theme.dart';
import 'ui/widgets/embedded_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Logs slow frames when run with TUFAPP_PERF=1 (does nothing otherwise).
  FrameLog.start();
  // Registers the license of the bundled Roboto font.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const ['Roboto'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });

  // Read settings first so the first frame is already in the chosen language. If
  // this fails, initialize reads them again and shows the error.
  AppSettings? settings;
  try {
    settings = await AppSettings.load();
  } on FileSystemException {
    settings = null;
  }
  appLanguage = settings?.language ?? AppLanguage.system;

  final controller = AppController()
    ..languageChoice = settings?.language
    ..themeMode = settings?.themeMode ?? AppThemeMode.dark
    ..zoom = settings?.zoom ?? 1;
  runApp(TufApp(controller: controller));
  controller.initialize(settings: settings);
  // Debug builds are always newer than what is published.
  kDebugMode ? controller.updates.loadVersion() : controller.updates.check();
}

/// Rebuilds the whole tree when the language changes (page, scroll positions and open routes are kept).
class TufApp extends StatefulWidget {
  const TufApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<TufApp> createState() => _TufAppState();
}

class _TufAppState extends State<TufApp> {
  late AppLanguage _shown = appLanguage;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  late StreamSubscription<String> _errors;
  late TaskbarProgress _taskbar;
  late final _observer = AppNavigatorObserver(widget.controller.history);

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onAppChanged);
    _errors = widget.controller.errors.listen(_showError);
    _taskbar = TaskbarProgress(widget.controller);
  }

  @override
  void didUpdateWidget(TufApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onAppChanged);
      widget.controller.addListener(_onAppChanged);
      _errors.cancel();
      _errors = widget.controller.errors.listen(_showError);
      _taskbar.dispose();
      _taskbar = TaskbarProgress(widget.controller);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onAppChanged);
    _errors.cancel();
    _taskbar.dispose();
    super.dispose();
  }

  /// Pops up a failure over whichever page is open. Only the latest one stays.
  void _showError(String message) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    final colors = Theme.of(messenger.context).colorScheme;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          showCloseIcon: true,
          backgroundColor: colors.surfaceContainerHighest,
          closeIconColor: colors.onSurfaceVariant,
          content: Row(
            spacing: 12,
            children: [
              Icon(Icons.error_outline, color: colors.error),
              Expanded(
                child: Text(
                  message,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.onSurface),
                ),
              ),
            ],
          ),
        ),
      );
  }

  void _onAppChanged() {
    if (_shown == appLanguage) return;
    setState(() => _shown = appLanguage);
    // Text is read from l10n during build, so rebuilding every element switches the language.
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) => AppScope(
    controller: widget.controller,
    child: ValueListenableBuilder<AppThemeMode>(
      valueListenable: widget.controller.themeModeNotifier,
      builder: (context, mode, _) => MaterialApp(
        title: 'TUFApp',
        debugShowCheckedModeBanner: false,
        locale: Locale(_shown.code),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildAppTheme(Brightness.light),
        darkTheme: buildAppTheme(Brightness.dark),
        themeMode: switch (mode) {
          AppThemeMode.system => ThemeMode.system,
          AppThemeMode.dark => ThemeMode.dark,
          AppThemeMode.light => ThemeMode.light,
        },
        navigatorKey: _navigatorKey,
        scaffoldMessengerKey: _messengerKey,
        navigatorObservers: [_observer, EmbeddedPage.routeObserver],
        builder: (context, child) =>
            AppShortcuts(app: widget.controller, navigatorKey: _navigatorKey, observer: _observer, child: child!),
        home: const AppShell(),
      ),
    ),
  );
}
