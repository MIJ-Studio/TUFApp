import 'package:material_ui/material_ui.dart';

import '../../app/paged_list.dart';
import '../../core/l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/page_layout.dart';
import '../app_shortcuts.dart';
import '../widgets/smooth_scroll.dart';

/// Scaffold for an infinite list page, shaped like the levels page:
/// title, toolbar, (filters), result count, list, footer.
class BrowsePage<T> extends StatefulWidget {
  const BrowsePage({
    super.key,
    required this.list,
    required this.title,
    required this.subtitle,
    required this.toolbar,
    required this.countText,
    required this.itemBuilder,
    required this.itemKey,
    required this.itemHeight,
    required this.emptyTitle,
    required this.endText,
    this.filter,
  });

  final PagedList<T> list;
  final String title;
  final String subtitle;
  final Widget toolbar;

  /// Filter card that expands below the toolbar.
  final Widget? filter;

  /// Result count text, like "63,029 passes".
  final String Function(int total) countText;
  final Widget Function(BuildContext context, T item, int index) itemBuilder;
  final Object Function(T item) itemKey;

  /// Height of one row (all rows are equally tall).
  final double itemHeight;
  final String emptyTitle;
  final String endText;

  @override
  State<BrowsePage<T>> createState() => _BrowsePageState<T>();
}

class _BrowsePageState<T> extends State<BrowsePage<T>> {
  static const _loadMoreThreshold = 600.0;
  static const _animateToTopLimit = 1500.0;

  final _scroll = SmoothScrollController();
  int _generation = -1;

  /// Rows before this index were already shown, so they are built without the entrance animation.
  int _shownCount = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _maybeLoadMore() {
    if (_scroll.hasClients && _scroll.position.extentAfter < _loadMoreThreshold) widget.list.loadMore();
  }

  /// Scrolls to the top on a new search and loads more if the list doesn't fill the screen.
  void _afterBuild(PagedList<T> list) {
    final generationChanged = list.generation != _generation;
    _generation = list.generation;
    if (generationChanged) _shownCount = 0;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!list.loading) _shownCount = list.items.length;
      if (generationChanged && _scroll.hasClients && _scroll.offset > 0) {
        if (_scroll.offset < _animateToTopLimit) {
          _scroll.animateTo(0, duration: Motion.slow, curve: Motion.curve);
        } else {
          _scroll.jumpTo(0);
        }
      }
      if (list.hasMore && !list.loadingMore && !list.loading) _maybeLoadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final list = widget.list;

    return PageCommandScope(
      commands: () => PageCommands(scroll: _scroll, refresh: list.reload),
      child: ListenableBuilder(
        listenable: list,
        builder: (context, _) {
          _afterBuild(list);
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.title, style: theme.textTheme.headlineMediumEmphasized),
                        const SizedBox(height: 4),
                        Text(
                          widget.subtitle,
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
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
                      children: [
                        FadeSwitcher(
                          alignment: Alignment.centerLeft,
                          child: Text(countText, key: ValueKey(countText), style: theme.textTheme.titleSmall),
                        ),
                        AnimatedOpacity(
                          opacity: list.loading ? 1 : 0,
                          duration: Motion.medium,
                          child: TickerMode(
                            enabled: list.loading,
                            child: const Padding(
                              padding: EdgeInsets.only(left: 12),
                              child: SizedBox.square(dimension: 24, child: LoadingIndicator()),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Dim the previous results while a new search runs.
                SliverAnimatedOpacity(
                  opacity: searching ? 0.45 : 1,
                  duration: Motion.medium,
                  sliver: PageRows(
                    count: list.items.length,
                    extentOf: (_) => widget.itemHeight,
                    itemBuilder: (context, index) {
                      final item = list.items[index];
                      final isNew = index >= _shownCount;
                      return Appear(
                        key: ValueKey((list.generation, widget.itemKey(item))),
                        animate: isNew,
                        delay: Duration(milliseconds: 35 * (index - _shownCount).clamp(0, 10)),
                        child: widget.itemBuilder(context, item, index),
                      );
                    },
                  ),
                ),
                PageSection(
                  child: _Footer(list: list, emptyTitle: widget.emptyTitle, endText: widget.endText),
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
  const _Footer({required this.list, required this.emptyTitle, required this.endText});

  final PagedList<Object?> list;
  final String emptyTitle;
  final String endText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
        child: EmptyState(icon: const Icon(Icons.search_off), title: emptyTitle, message: l10n.tryDifferentFilters),
      );
    } else if (!list.hasMore && !list.loading) {
      content = Padding(
        key: const ValueKey('end'),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Text(endText, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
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
    required this.onChanged,
    this.onSubmitted,
  });

  final String initialText;

  /// For pages that also change the text from outside.
  final TextEditingController? controller;
  final String hint;

  /// Small text at the end of the box, such as how many items are shown.
  final String? note;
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
    leading: const Icon(Icons.search),
    elevation: const WidgetStatePropertyAll(0),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 16)),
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
        builder: (context, _) => FadeSwitcher(
          scale: true,
          duration: Motion.fast,
          child: _controller.text.isNotEmpty
              ? IconButton(
                  key: const ValueKey('clear'),
                  tooltip: l10n.clearSearch,
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _controller.clear();
                    widget.onChanged('');
                    widget.onSubmitted?.call();
                  },
                )
              : const SizedBox.square(key: ValueKey('empty'), dimension: 40),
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
  Widget build(BuildContext context) => DropdownMenu<T>(
    // The selected label is only filled in on creation, so recreate the menu when it changes from outside
    // or the language changes.
    key: ValueKey((selected, appLanguage)),
    initialSelection: selected,
    label: Text(l10n.sort),
    width: width,
    menuHeight: 420,
    onSelected: (value) {
      if (value != null) onChanged(value);
    },
    dropdownMenuEntries: [for (final value in values) DropdownMenuEntry(value: value, label: labelOf(value))],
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
