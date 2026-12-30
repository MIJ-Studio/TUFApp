import 'package:material_ui/material_ui.dart';

import '../../app/paged_list.dart';
import '../../core/l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/page_layout.dart';
import '../widgets/select_menu.dart';
import '../app_shortcuts.dart';
import '../widgets/smooth_scroll.dart';

/// Scaffold for an infinite list page, shaped like the levels page:
/// title, toolbar, (filters), result count, list, footer.
class BrowsePage<T> extends StatefulWidget {
  const BrowsePage({
    super.key,
    required this.list,
    required this.title,
    required this.toolbar,
    required this.countText,
    required this.itemBuilder,
    required this.itemKey,
    required this.itemHeight,
    required this.emptyTitle,
    this.filter,
    this.filterSummary,
  });

  final PagedList<T> list;
  final String title;
  final Widget toolbar;

  /// Filter card that expands below the toolbar.
  final Widget? filter;

  /// Compact active-filter chips shown inline beside the result count while [filter] is collapsed.
  final Widget? filterSummary;

  /// Result count text, like "63,029 passes".
  final String Function(int total) countText;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;
  final Object Function(T item) itemKey;

  /// Height of one row (all rows are equally tall).
  final double itemHeight;
  final String emptyTitle;

  @override
  State<BrowsePage<T>> createState() => _BrowsePageState<T>();
}

class _BrowsePageState<T> extends State<BrowsePage<T>> {
  static const _loadMoreThreshold = 600.0;
  static const _animateToTopLimit = 1500.0;

  final _scroll = SmoothScrollController();
  int _generation = -1;

  /// Incremented when new results arrive; part of row keys so new results replay the entrance animation.
  int _resultsVersion = 0;
  bool _wasLoading = false;

  /// Rows before this index were already shown, so they are built without the entrance animation.
  int _shownCount = 0;
  bool _postFrameScheduled = false;
  bool _pendingScrollToTop = false;

  @override
  void initState() {
    super.initState();
    _generation = widget.list.generation;
    _wasLoading = widget.list.loading;
    _shownCount = widget.list.loading ? 0 : widget.list.items.length;
    widget.list.addListener(_onListChanged);
    _scroll.addListener(_maybeLoadMore);
    _schedulePostFrame();
  }

  @override
  void didUpdateWidget(BrowsePage<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.list != widget.list) {
      oldWidget.list.removeListener(_onListChanged);
      widget.list.addListener(_onListChanged);
      _generation = widget.list.generation;
      _wasLoading = widget.list.loading;
      _shownCount = widget.list.loading ? 0 : widget.list.items.length;
      _schedulePostFrame();
    }
  }

  @override
  void dispose() {
    widget.list.removeListener(_onListChanged);
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (_scroll.hasClients && _scroll.position.extentAfter < _loadMoreThreshold) widget.list.loadMore();
  }

  void _onListChanged() {
    final list = widget.list;
    if (list.generation != _generation) {
      _generation = list.generation;
      _pendingScrollToTop = true;
    }
    if (_wasLoading && !list.loading) {
      _resultsVersion++;
      _shownCount = 0;
    }
    _wasLoading = list.loading;
    _schedulePostFrame();
  }

  /// Scrolls to the top on a new search and loads more if the list doesn't fill the screen.
  void _schedulePostFrame() {
    if (_postFrameScheduled) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (!mounted) return;
      final list = widget.list;
      if (!list.loading) _shownCount = list.items.length;
      if (_pendingScrollToTop) {
        _pendingScrollToTop = false;
        if (_scroll.hasClients && _scroll.offset > 0) {
          if (_scroll.offset < _animateToTopLimit) {
            _scroll.animateTo(0, duration: Motion.slow, curve: Motion.curve);
          } else {
            _scroll.jumpTo(0);
          }
        }
      }
      if (list.hasMore && !list.loadingMore && !list.loading) _maybeLoadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.list;

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: list.reload),
      child: ListenableBuilder(
        listenable: list,
        builder: (context, _) {
          final searching = list.loading && list.items.isNotEmpty;
          final countText = list.error != null || list.awaitsFirstItems ? '' : widget.countText(list.total);

          return SmoothScrollbar(
            controller: _scroll,
            toTopButton: true,
            builder: (context, behavior) => CustomScrollView(
              controller: _scroll,
              scrollBehavior: behavior,
              slivers: [
                PageSection(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: PageTitle(
                      title: widget.title,
                      trailing: [
                        IconButton(tooltip: l10n.refresh, onPressed: list.reload, icon: const Icon(Icons.refresh)),
                      ],
                    ),
                  ),
                ),
                PageSection(
                  child: Padding(padding: const EdgeInsets.only(top: 16), child: widget.toolbar),
                ),
                if (widget.filter case final filter?) PageSection(child: filter),
                PageSection(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    child: Row(
                      spacing: 12,
                      children: [
                        ResultCount(text: countText, replacing: searching),
                        if (widget.filterSummary case final summary?) Expanded(child: summary),
                      ],
                    ),
                  ),
                ),
                // Dim the previous results while a new search runs.
                SliverAnimatedOpacity(
                  opacity: searching ? 0.45 : 1,
                  duration: Motion.medium,
                  curve: Motion.standard,
                  sliver: PageRows(
                    count: list.items.length,
                    extentOf: (_) => widget.itemHeight,
                    itemBuilder: (context, index) {
                      final item = list.items[index];
                      final isNew = !list.loading && index >= _shownCount;
                      return Appear(
                        key: ValueKey((_resultsVersion, widget.itemKey(item))),
                        animate: isNew,
                        delay: Appear.stagger(index - _shownCount),
                        child: widget.itemBuilder(context, item, index),
                      );
                    },
                  ),
                ),
                PageSection(
                  child: _Footer(list: list, emptyTitle: widget.emptyTitle),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({required this.list, required this.emptyTitle});

  final PagedList<Object?> list;
  final String emptyTitle;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    if (list.error case final error? when list.items.isEmpty) {
      content = Padding(
        key: const ValueKey('error'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(
          icon: const Icon(Icons.cloud_off),
          title: l10n.couldntLoadTheList,
          message: error,
          action: FilledButton(onPressed: list.reload, child: Text(l10n.retry)),
        ),
      );
    } else if (list.loadMoreError case final message?) {
      content = LoadMoreError(key: const ValueKey('more-error'), message: message, onRetry: list.retryLoadMore);
    } else if (list.loadingMore || list.awaitsFirstItems) {
      content = const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.all(24),
        child: Center(child: LoadingIndicator()),
      );
    } else if (!list.loading && list.items.isEmpty) {
      content = Padding(
        key: const ValueKey('empty'),
        padding: const EdgeInsets.only(top: 32),
        child: EmptyState(icon: const Icon(Icons.search_off), title: emptyTitle),
      );
    } else {
      content = const SizedBox(key: ValueKey('none'), width: double.infinity);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 32),
      child: AnimatedSize(
        duration: Motion.medium,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: FadeSwitcher(alignment: Alignment.topCenter, child: content),
      ),
    );
  }
}

/// Search box of a list page.
class BrowseSearchBar extends StatefulWidget {
  const BrowseSearchBar({
    super.key,
    this.initialText = '',
    this.controller,
    required this.hint,
    this.note,
    this.compact = false,
    required this.onChanged,
    this.onSubmitted,
  });

  final String initialText;

  /// For pages that also change the text from outside.
  final TextEditingController? controller;
  final String hint;

  /// Small text at the end of the box, such as how many items are shown.
  final String? note;

  /// Shorter height (40 px) for inline toolbars.
  final bool compact;
  final ValueChanged<String> onChanged;

  /// Enter, or clearing the text: search now instead of waiting for the typing to pause.
  final VoidCallback? onSubmitted;

  @override
  State<BrowseSearchBar> createState() => _BrowseSearchBarState();
}

class _BrowseSearchBarState extends State<BrowseSearchBar> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController(text: widget.initialText));

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SearchBar(
    controller: _controller,
    focusNode: PageCommandScope.searchFocusOf(context),
    hintText: widget.hint,
    constraints: widget.compact ? const BoxConstraints(minHeight: 40, maxHeight: 40) : null,
    leading: Icon(Icons.search, size: widget.compact ? 18 : 24),
    elevation: const WidgetStatePropertyAll(0),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: widget.compact ? 12 : 16)),
    onChanged: widget.onChanged,
    onSubmitted: (_) => widget.onSubmitted?.call(),
    trailing: [
      if (widget.note case final note?)
        Text(
          note,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ListenableBuilder(
        listenable: _controller,
        // Takes no room while there is nothing to clear, so the note ends where the box does.
        builder: (context, _) => AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          child: FadeSwitcher(
            scale: true,
            duration: Motion.fast,
            child: _controller.text.isNotEmpty
                ? IconButton(
                    key: const ValueKey('clear'),
                    tooltip: l10n.clearSearch,
                    style: widget.compact ? IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall) : null,
                    icon: Icon(Icons.close, size: widget.compact ? 18 : 24),
                    onPressed: () {
                      _controller.clear();
                      widget.onChanged('');
                      widget.onSubmitted?.call();
                    },
                  )
                : const SizedBox.shrink(key: ValueKey('empty')),
          ),
        ),
      ),
    ],
  );
}

/// Picks what a list is sorted by.
class SortMenu<T> extends StatelessWidget {
  const SortMenu({
    super.key,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
    this.width = 180,
  });

  final List<T> values;
  final String Function(T value) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) => SelectMenu<T>(
    label: l10n.sort,
    width: width,
    choices: [for (final value in values) (value, labelOf(value))],
    selected: selected,
    onChanged: onChanged,
  );
}

/// Toggles ascending/descending order.
class OrderButton extends StatelessWidget {
  const OrderButton({super.key, required this.descending, required this.onPressed});

  final bool descending;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton.filledTonal(
    tooltip: descending ? l10n.descending : l10n.ascending,
    onPressed: onPressed,
    icon: AnimatedRotation(
      turns: descending ? 0 : 0.5,
      duration: Motion.spring.duration,
      curve: Motion.spring,
      child: const Icon(Icons.arrow_downward),
    ),
  );
}

/// Opens and closes the filter card; the badge counts the filters in use.
class FilterButton extends StatelessWidget {
  const FilterButton({super.key, required this.open, required this.count, required this.onPressed});

  final bool open;
  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Badge(
    isLabelVisible: count > 0,
    label: Text('$count'),
    child: FilledButton.tonalIcon(
      isSelected: open,
      style: toggleButtonStyle(Theme.of(context).colorScheme),
      onPressed: onPressed,
      icon: const Icon(Icons.tune),
      label: Text(l10n.filter),
    ),
  );
}
