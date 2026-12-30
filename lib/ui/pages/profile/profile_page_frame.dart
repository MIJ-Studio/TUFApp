import 'package:material_ui/material_ui.dart';

import '../../../app/controllers.dart';
import '../../../app/paged_list.dart';
import '../../../core/l10n.dart';
import '../../../core/tuf_api_client.dart';
import '../../widgets/common.dart';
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
    _scroll.dispose();
    _list?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = await widget.load(context);
      if (!mounted) return;
      _list?.dispose();
      final list = widget.createList?.call(AppScope.of(context).api, data);
      list?.addListener(_onListChanged);
      setState(() {
        _data = data;
        _list = list;
      });
      list?.reload();
    } on TufApiException catch (e) {
      if (mounted) setState(() => _error = e.statusCode == 404 ? l10n.notFound : e.message);
    } on Object catch (e) {
      // Unexpected errors (like a changed response format) must not leave the page loading forever.
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// If a short list doesn't fill the screen, keep loading without scrolling.
  void _onListChanged() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) _maybeLoadMore();
  });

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
            PageRows(
              count: list.items.length,
              extentOf: (index) => LevelCard.heightOf(compact: false) + (extra?.call(data, list, index) ?? 0),
              itemBuilder: (context, index) => item(context, data, list, index),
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
      body = SmoothScrollbar(
        key: const ValueKey('content'),
        controller: _scroll,
        toTopButton: true,
        builder: (context, behavior) => list == null
            ? _content(context, behavior, data)
            : ListenableBuilder(listenable: list, builder: (context, _) => _content(context, behavior, data)),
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
        body: FadeSwitcher(child: body),
      ),
    );
  }
}
