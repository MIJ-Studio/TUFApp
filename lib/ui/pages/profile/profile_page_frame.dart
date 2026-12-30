import 'package:material_ui/material_ui.dart';

import '../../../app/controllers.dart';
import '../../../app/paged_list.dart';
import '../../../core/l10n.dart';
import '../../../core/tuf_api_client.dart';
import '../../widgets/common.dart';
import '../../widgets/context_menu.dart';
import '../../widgets/level_card.dart';
import '../../widgets/motion.dart';
import '../../widgets/page_layout.dart';
import '../../widgets/smooth_scroll.dart';
import 'profile_list_view.dart';
import '../../app_shortcuts.dart';

/// Shared frame of player and creator pages, shaped like the level page:
/// top bar, centered content (header card and modules), and a long list at the bottom (passes or levels).
/// The long list scrolls with the page and loads the next batch near the end.
class ProfilePageFrame<T> extends StatefulWidget {
  const ProfilePageFrame({
    super.key,
    required this.load,
    required this.titleOf,
    required this.builder,
    this.webUrl,
    this.createList,
    this.listHeader,
    this.itemBuilder,
    this.extraItemHeight,
    this.emptyTitle,
  });

  /// Loads the page content.
  final Future<T> Function(BuildContext context) load;
  final String Function(T data) titleOf;

  /// Optional TUF website URL for this profile, shown as copy / open-in-browser actions in the app bar.
  final String? webUrl;

  /// Header and modules.
  final List<Widget> Function(BuildContext context, T data) builder;

  /// The long list at the bottom, or null.
  final PagedList<Object>? Function(TufApiClient api, T data)? createList;
  final Widget Function(BuildContext context, T data, PagedList<Object> list)? listHeader;
  final Widget Function(BuildContext context, T data, PagedList<Object> list, int index)? itemBuilder;

  /// What an item adds below its card (level cards and pass rows are equally tall), 0 if null.
  final double Function(T data, PagedList<Object> list, int index)? extraItemHeight;

  /// Title shown when the list is empty; "Nothing here" if null.
  final String? emptyTitle;

  @override
  State<ProfilePageFrame<T>> createState() => _ProfilePageFrameState<T>();
}

class _ProfilePageFrameState<T> extends State<ProfilePageFrame<T>> {
  final _scroll = SmoothScrollController();
  T? _data;
  PagedList<Object>? _list;
  String? _error;
  bool _started = false;
  bool _refreshing = false;

  /// Incremented when new results finish loading; part of row keys so new results replay the entrance animation.
  int _resultsVersion = 0;
  bool _wasLoading = false;

  /// Rows before this index were already shown, so they are built without the entrance animation.
  int _shownCount = 0;
  bool _postFrameScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  @override
  void dispose() {
    _list?.removeListener(_onListChanged);
    _scroll.dispose();
    _list?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _refreshing = _data != null;
    });
    try {
      final data = await widget.load(context);
      if (!mounted) return;
      _list?.removeListener(_onListChanged);
      _list?.dispose();
      final list = widget.createList?.call(AppScope.of(context).api, data);
      list?.addListener(_onListChanged);
      setState(() {
        _data = data;
        _list = list;
        _refreshing = false;
        _resultsVersion++;
        _wasLoading = false;
        _shownCount = 0;
      });
      list?.reload();
    } on TufApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.statusCode == 404 ? l10n.notFound : e.message;
          _refreshing = false;
        });
      }
    } on Object catch (e) {
      // Unexpected errors (like a changed response format) must not leave the page loading forever.
      if (mounted) {
        setState(() {
          _error = '$e';
          _refreshing = false;
        });
      }
    }
  }

  void _onListChanged() {
    final list = _list;
    if (list == null) return;
    if (_wasLoading && !list.loading) {
      _resultsVersion++;
      _shownCount = 0;
    }
    _wasLoading = list.loading;
    _schedulePostFrame();
  }

  /// Tracks shown rows and keeps loading if a short list doesn't fill the screen.
  void _schedulePostFrame() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      final list = _list;
      if (!mounted || list == null) return;
      if (!list.loading) _shownCount = list.items.length;
      _maybeLoadMore();
    });
  }

  void _maybeLoadMore() {
    final list = _list;
    if (list == null || !_scroll.hasClients || _scroll.position.extentAfter > 600) return;
    list.loadMore();
  }

  Widget _content(BuildContext context, ScrollBehavior behavior, T data) {
    final list = _list;
    final header = widget.listHeader;
    final item = widget.itemBuilder;
    final extra = widget.extraItemHeight;
    final searching = list != null && list.loading && list.items.isNotEmpty;
    return CustomScrollView(
      controller: _scroll,
      scrollBehavior: behavior,
      slivers: [
        for (final (index, child) in widget.builder(context, data).indexed)
          PageSection(
            child: index == 0 ? Padding(padding: const EdgeInsets.only(top: 16), child: child) : child,
          ),
        if (list != null) ...[
          if (header != null) PageSection(child: header(context, data, list)),
          if (item != null)
            // Dim the previous results while a new search or sort runs.
            SliverAnimatedOpacity(
              opacity: searching ? 0.45 : 1,
              duration: Motion.medium,
              curve: Motion.standard,
              sliver: PageRows(
                count: list.items.length,
                extentOf: (index) => LevelCard.heightOf(compact: false) + (extra?.call(data, list, index) ?? 0),
                itemBuilder: (context, index) {
                  final isNew = !list.loading && index >= _shownCount;
                  return Appear(
                    key: ValueKey((_resultsVersion, list.keyAt(index))),
                    animate: isNew,
                    delay: Appear.stagger(index - _shownCount),
                    child: item(context, data, list, index),
                  );
                },
              ),
            ),
          PageSection(
            child: ProfileListFooter(list: list, emptyTitle: widget.emptyTitle ?? l10n.nothingHere),
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final error = _error;
    final list = _list;

    final Widget body;
    if (data != null) {
      body = AnimatedOpacity(
        key: const ValueKey('content'),
        opacity: _refreshing ? 0.55 : 1,
        duration: Motion.medium,
        curve: Motion.standard,
        child: SmoothScrollbar(
          controller: _scroll,
          toTopButton: true,
          builder: (context, behavior) => list == null
              ? _content(context, behavior, data)
              : ListenableBuilder(listenable: list, builder: (context, _) => _content(context, behavior, data)),
        ),
      );
    } else if (error != null) {
      body = Center(
        key: const ValueKey('error'),
        child: EmptyState(
          icon: const Icon(Icons.person_off_outlined),
          title: l10n.couldntOpenThePage,
          message: error,
          action: FilledButton(onPressed: _load, child: Text(l10n.retry)),
        ),
      );
    } else {
      body = const Center(key: ValueKey('loading'), child: LoadingIndicator());
    }

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: _load),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: l10n.back,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          title: Text(data == null ? '' : widget.titleOf(data)),
          actions: [
            IconButton(tooltip: l10n.refresh, onPressed: _load, icon: const Icon(Icons.refresh)),
            if (widget.webUrl case final url?) ...[
              CopyLinkButton(text: url),
              IconButton(
                tooltip: l10n.openInBrowser,
                onPressed: () => AppScope.of(context).openLink(url),
                icon: const Icon(Icons.open_in_new),
              ),
            ],
            const SizedBox(width: 8),
          ],
        ),
        body: ContextMenuHost(child: FadeSwitcher(child: body)),
      ),
    );
  }
}
