import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../app/controllers.dart';
import '../core/l10n.dart';
import 'app_shortcuts.dart';
import 'pages/clears_page.dart';
import 'pages/creators_page.dart';
import 'pages/leaderboard_page.dart';
import 'pages/levels_page.dart';
import 'pages/library_page.dart';
import 'pages/packs_page.dart';
import 'pages/settings_page.dart';
import 'widgets/activity_button.dart';
import 'widgets/context_menu.dart';
import 'widgets/hover_tip.dart';
import 'widgets/motion.dart';
import 'widgets/setup_dialog.dart';
import 'widgets/update_button.dart';

/// App bar and tabs. All pages stay alive and are stacked, so scroll positions and input survive switching tabs.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: AppPage.values.length, vsync: this);
  AppController? _app;
  bool _setupOpen = false;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTabChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!identical(app, _app)) {
      _app?.removeListener(_checkSetup);
      _app?.pageNotifier.removeListener(_syncTabWithPage);
      _app = app;
      app.addListener(_checkSetup);
      app.pageNotifier.addListener(_syncTabWithPage);
      _tabs.index = app.page.index;
      _checkSetup();
    }
  }

  @override
  void dispose() {
    _app?.removeListener(_checkSetup);
    _app?.pageNotifier.removeListener(_syncTabWithPage);
    _tabs.dispose();
    super.dispose();
  }

  void _checkSetup() {
    if (_setupOpen || !(_app?.needsSetup ?? false)) return;
    _setupOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !(_app?.needsSetup ?? false)) {
        _setupOpen = false;
        return;
      }
      await SetupDialog.show(context);
      _setupOpen = false;
    });
  }

  void _onTabChanged() => _app?.setPage(AppPage.values[_tabs.index]);

  /// Follows page changes made elsewhere (e.g. the "Browse levels" button).
  void _syncTabWithPage() {
    final index = _app!.page.index;
    if (_tabs.index != index) _tabs.animateTo(index);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        // The window title already names the app, so the bar holds just the tabs and status.
        toolbarHeight: kTextTabBarHeight,
        titleSpacing: 0,
        flexibleSpace: const Align(alignment: Alignment.bottomCenter, child: Divider(height: 1)),
        // The title slot leaves the height unbounded, so the layout is given the bar's height.
        title: SizedBox(
          height: kTextTabBarHeight,
          child: CustomMultiChildLayout(
            delegate: _TabsThenStatus(),
            children: [
              LayoutId(
                id: _BarSlot.tabs,
                child: TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerHeight: 0,
                  tabs: [
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [const Icon(Icons.search, size: 18), const SizedBox(width: 8), Text(l10n.levels)],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.inventory_2_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(l10n.packs),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.flag_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(l10n.passes),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.leaderboard_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(l10n.leaderboard),
                        ],
                      ),
                    ),
                    Tab(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.handyman_outlined, size: 18),
                          const SizedBox(width: 8),
                          Text(l10n.creators),
                        ],
                      ),
                    ),
                    Tab(
                      child: ListenableBuilder(
                        listenable: app.library,
                        builder: (context, _) => AnimatedSize(
                          duration: Motion.medium,
                          curve: Motion.curve,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.download_done, size: 18),
                              const SizedBox(width: 8),
                              Text(l10n.library),
                              if (app.library.installedCount > 0) ...[
                                const SizedBox(width: 8),
                                Badge(
                                  label: Text('${app.library.installedCount}'),
                                  backgroundColor: theme.colorScheme.secondaryContainer,
                                  textColor: theme.colorScheme.onSecondaryContainer,
                                ),
                              ],
                              if (app.library.updateCount > 0) ...[
                                const SizedBox(width: 4),
                                HoverTip(
                                  message: l10n.levelsToUpdate(app.library.updateCount),
                                  child: Badge(
                                    label: Text('↑${app.library.updateCount}'),
                                    backgroundColor: theme.colorScheme.primary,
                                    textColor: theme.colorScheme.onPrimary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              LayoutId(
                id: _BarSlot.status,
                child: ValueListenableBuilder<String>(
                  valueListenable: app.statusNotifier,
                  builder: (context, status, _) => FadeSwitcher(
                    alignment: Alignment.centerRight,
                    child: HoverTip.whenCut(
                      key: ValueKey(status),
                      message: status,
                      child: Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          const UpdateButton(),
          const ActivityButton(),
          const SizedBox(width: 8),
          IconButton(
            tooltip: l10n.settings,
            onPressed: () => SettingsPage.open(context),
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ContextMenuHost(
        child: ValueListenableBuilder<AppPage>(
          valueListenable: app.pageNotifier,
          builder: (context, page, _) => Stack(
            fit: StackFit.expand,
            children: [
              _PageLayer(page: AppPage.levels, active: page, child: const LevelsPage()),
              _PageLayer(page: AppPage.packs, active: page, child: const PacksPage()),
              _PageLayer(page: AppPage.clears, active: page, child: const ClearsPage()),
              _PageLayer(page: AppPage.leaderboard, active: page, child: const LeaderboardPage()),
              _PageLayer(page: AppPage.creators, active: page, child: const CreatorsPage()),
              _PageLayer(page: AppPage.library, active: page, child: const LibraryPage()),
            ],
          ),
        ),
      ),
    );
  }
}

enum _BarSlot { tabs, status }

/// Lays the tabs out first; the status text gets the room left on the right, up to 480 wide.
class _TabsThenStatus extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final tabs = layoutChild(_BarSlot.tabs, BoxConstraints.loose(size));
    positionChild(_BarSlot.tabs, Offset(0, size.height - tabs.height));
    final room = (size.width - tabs.width - 16).clamp(0.0, 480.0);
    final status = layoutChild(_BarSlot.status, BoxConstraints.loose(Size(room, size.height)));
    positionChild(_BarSlot.status, Offset(size.width - status.width, (size.height - status.height) / 2));
  }

  @override
  bool shouldRelayout(_TabsThenStatus oldDelegate) => false;
}

/// The visible page fades in; hidden pages keep their state but ignore input.
class _PageLayer extends StatelessWidget {
  const _PageLayer({required this.page, required this.active, required this.child});

  final AppPage page;

  /// The page currently shown.
  final AppPage active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final active = page == this.active;
    return IgnorePointer(
      ignoring: !active,
      child: ExcludeFocus(
        excluding: !active,
        // RepaintBoundary: while fading, the page isn't repainted every
        // frame; only the opacity of the cached picture changes.
        // (A slide was dropped because it forces a repaint every frame.)
        child: RepaintBoundary(
          child: AnimatedOpacity(
            opacity: active ? 1 : 0,
            duration: Motion.fast,
            curve: Motion.standard,
            // Pause animations (spinners etc.) on hidden pages.
            child: TickerMode(
              enabled: active,
              child: _KeepLayoutWhileHidden(
                hidden: !active,
                child: PageTab(page: page, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hidden pages don't follow the window size until they are shown again; laying out all six pages on every frame of
/// a window resize makes it stutter.
class _KeepLayoutWhileHidden extends SingleChildRenderObjectWidget {
  const _KeepLayoutWhileHidden({required this.hidden, required super.child});

  final bool hidden;

  @override
  _RenderKeepLayoutWhileHidden createRenderObject(BuildContext context) => _RenderKeepLayoutWhileHidden(hidden);

  @override
  void updateRenderObject(BuildContext context, _RenderKeepLayoutWhileHidden renderObject) =>
      renderObject.hidden = hidden;
}

class _RenderKeepLayoutWhileHidden extends RenderProxyBox {
  _RenderKeepLayoutWhileHidden(this._hidden);

  /// Constraints of the last layout while shown.
  BoxConstraints? _shown;

  bool _hidden;
  set hidden(bool value) {
    if (value == _hidden) return;
    _hidden = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    if (!_hidden || _shown == null) _shown = constraints;
    child?.layout(_shown!);
    size = constraints.biggest;
  }
}
