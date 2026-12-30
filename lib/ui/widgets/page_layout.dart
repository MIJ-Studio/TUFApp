import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';
import 'labels.dart';
import 'motion.dart';
import 'slide_overflow.dart';

/// Page content: fills the width, up to [pageMaxWidth] in the center.
class PageWidth extends StatelessWidget {
  const PageWidth({super.key, required this.child});

  /// Space left and right of the content.
  static const gutter = 24.0;

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: pageMaxWidth),
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: gutter),
          child: child,
        ),
      ),
    ),
  );
}

/// One [PageWidth] part of a page's scroll view.
class PageSection extends StatelessWidget {
  const PageSection({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(child: PageWidth(child: child));
}

/// Top of a tab: its name. Equally tall on every tab, so nothing jumps when switching between them.
class PageTitle extends StatelessWidget {
  const PageTitle({
    super.key,
    required this.title,
    this.note = '',
    this.chips = const [],
    this.trailing = const [],
  });

  final String title;

  /// Dim text next to the title (a count, etc.).
  final String note;

  /// Small status/metric chips shown beside the title instead of plain [note] text.
  final List<Widget> chips;
  final List<Widget> trailing;

  /// Height of the row, that of a button, so tabs with and without trailing actions match.
  static const _height = 40.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _height),
      child: Row(
        spacing: 8,
        children: [
          Expanded(
            child: chips.isNotEmpty
                ? Row(
                    spacing: 12,
                    children: [
                      EvenText(title, style: theme.textTheme.headlineMediumEmphasized),
                      Expanded(
                        child: SlideOverflow(
                          child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: chips),
                        ),
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    spacing: 16,
                    children: [
                      EvenText(title, style: theme.textTheme.headlineMediumEmphasized),
                      Expanded(
                        child: FadeSwitcher(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            note,
                            key: ValueKey(note),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

/// Heading of a part of a page, with buttons on the right.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.loading = false,
    this.trailing = const [],
  });

  final String title;

  /// Dim text next to the title (a count, etc.).
  final String? subtitle;

  /// Whether updated items for this section are being loaded in place.
  final bool loading;
  final List<Widget> trailing;

  /// Height of the row, that of a button, so the gaps are the same with and without buttons.
  static const _height = 40.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _height),
        child: Row(
          spacing: 8,
          children: [
            Text(title, style: theme.textTheme.titleLargeEmphasized),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Row(
                  spacing: 12,
                  children: [
                    Flexible(
                      child: FadeSwitcher(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          subtitle ?? '',
                          key: ValueKey(subtitle),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ),
                    ),
                    AnimatedOpacity(
                      opacity: loading ? 1 : 0,
                      duration: Motion.medium,
                      curve: Motion.standard,
                      child: TickerMode(
                        enabled: loading,
                        child: const SizedBox.square(dimension: 24, child: LoadingIndicator()),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ...trailing,
          ],
        ),
      ),
    );
  }
}

/// How many results a list has.
class ResultCount extends StatelessWidget {
  const ResultCount({super.key, required this.text, required this.replacing});

  /// Empty while the number isn't known.
  final String text;

  /// Whether other results are on the way, shown by a small indicator. Without results on screen the list has a large
  /// one in their place, and a second one here would be too much.
  final bool replacing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 24),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FadeSwitcher(
          alignment: Alignment.centerLeft,
          child: Text(text, key: ValueKey(text), style: Theme.of(context).textTheme.titleSmall),
        ),
        AnimatedSize(
          duration: Motion.medium,
          curve: Motion.curve,
          alignment: Alignment.centerLeft,
          child: replacing
              ? const Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: SizedBox.square(dimension: 20, child: LoadingIndicator()),
                )
              : const SizedBox.shrink(),
        ),
      ],
    ),
  );
}

/// Rows of a page whose heights are known without building them (see [KnownExtentList]).
class PageRows extends StatelessWidget {
  const PageRows({super.key, required this.count, required this.extentOf, required this.itemBuilder});

  /// Space below every row, part of its extent.
  static const gap = 8.0;

  final int count;

  /// Height of a row, without the [gap].
  final double Function(int index) extentOf;
  final IndexedWidgetBuilder itemBuilder;

  static Widget row(Widget child) => PageWidth(
    child: Padding(
      padding: const EdgeInsets.only(bottom: gap),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => KnownExtentList(
    count: count,
    extentOf: (index) => extentOf(index) + gap,
    delegate: SliverChildBuilderDelegate(childCount: count, (context, index) => row(itemBuilder(context, index))),
  );
}

/// A list that is told how tall each child is.
///
/// Jumping far in a plain [SliverList] (End, dragging the scrollbar, a new search) builds every child in between to
/// find out where things are, which freezes the app for a second in a list of hundreds. Here only the children on
/// screen are built, and the scrollbar knows the exact length.
class KnownExtentList extends SliverVariedExtentList {
  KnownExtentList({super.key, required this.count, required this.extentOf, required super.delegate})
    : super(itemExtentBuilder: (index, _) => index < count ? extentOf(index) : null);

  final int count;
  final double Function(int index) extentOf;

  /// The exact length; by default it is guessed from the children on screen, so the scrollbar jumps while scrolling
  /// past rows of different heights.
  @override
  double? estimateMaxScrollOffset(
    SliverConstraints? constraints,
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) {
    var length = trailingScrollOffset;
    for (var index = lastIndex + 1; index < count; index++) {
      length += extentOf(index);
    }
    return length;
  }
}
