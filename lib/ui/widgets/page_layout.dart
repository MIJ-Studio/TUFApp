import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'common.dart';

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
