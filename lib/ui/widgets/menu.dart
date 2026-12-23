import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'motion.dart';
import 'smooth_scroll.dart';

/// Opens and closes a menu the way every menu of the app does: it grows out of what opened it, and fades away when it
/// closes, so the effect of a click on a choice isn't cut off.
///
/// The state builds a [RawMenuAnchor] with [menu], [handleMenuOpen], [handleMenuClose] and [buildMenu].
mixin MenuHost<T extends StatefulWidget> on State<T>, SingleTickerProviderStateMixin<T> {
  final menu = MenuController();
  final _menuFocus = FocusScopeNode(debugLabel: 'menu', traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);
  late final AnimationController _animation;
  late final CurvedAnimation _curve;

  /// What had the focus before the menu opened; it gets it back.
  FocusNode? _previousFocus;

  /// Stays the same while the menu closes, or it would jump when choosing something changes the size of the button.
  Rect _anchor = Rect.zero;

  /// False once the page is in the background, where animations stand still.
  bool _onScreen = true;

  /// Shows and hides the screen the open menu is on.
  Animation<double>? _screen;

  /// False as soon as the menu starts to close.
  bool get isMenuOpen => menu.isOpen && _animation.status != AnimationStatus.reverse;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: Motion.fast, reverseDuration: Motion.fast);
    _curve = CurvedAnimation(parent: _animation, curve: Motion.enter, reverseCurve: Motion.exitReversed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScreen = TickerMode.valuesOf(context).enabled;
    // Another tab or screen was opened. The menu may be closing already, because of the click that did it.
    final inFront = _onScreen && (ModalRoute.isCurrentOf(context) ?? true);
    if (!inFront && menu.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) hideMenu();
      });
    }
  }

  @override
  void dispose() {
    _screen?.removeStatusListener(_closeWithScreen);
    _curve.dispose();
    _animation.dispose();
    _menuFocus.dispose();
    super.dispose();
  }

  void showMenuAt([Offset? position]) {
    FocusManager.instance.applyFocusChangesIfNeeded();
    if (!_menuFocus.hasFocus) _previousFocus = FocusManager.instance.primaryFocus;
    menu.open(position: position);
  }

  void hideMenu() {
    if (menu.isOpen) menu.close();
  }

  /// Going back from the screen closes the menu with it. Screens that are left aren't told in another way.
  void _closeWithScreen(AnimationStatus status) {
    if (status == AnimationStatus.reverse) hideMenu();
  }

  void handleMenuOpen(Offset? position, VoidCallback showOverlay) {
    _screen?.removeStatusListener(_closeWithScreen);
    _screen = ModalRoute.of(context)?.animation?..addStatusListener(_closeWithScreen);
    showOverlay();
    _animation.forward(from: 0);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isMenuOpen) _menuFocus.requestFocus();
    });
  }

  void handleMenuClose(VoidCallback hideOverlay) {
    // In the background the animation would never finish, and the menu would stay over the other pages.
    if (_onScreen && _animation.status == AnimationStatus.reverse) return;
    if (_menuFocus.hasFocus && (_previousFocus?.context?.mounted ?? false)) _previousFocus!.requestFocus();
    _previousFocus = null;
    if (_onScreen) {
      _animation.reverse().whenComplete(hideOverlay);
    } else {
      _animation.value = 0;
      hideOverlay();
    }
    setState(() {});
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _menuFocus.nextFocus();
      case LogicalKeyboardKey.arrowUp:
        _menuFocus.previousFocus();
      case LogicalKeyboardKey.escape:
        hideMenu();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// The open menu next to [anchor], at least [minWidth] wide, or as wide as the anchor.
  ///
  /// It opens down from the anchor's left edge, or up or from its right edge where there is no room. With [alignEnd]
  /// it always starts at the right edge.
  Widget buildMenu(
    RawMenuOverlayInfo info, {
    required Rect anchor,
    required Widget child,
    double gap = 0,
    double? minWidth,
    bool alignEnd = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    if (isMenuOpen) _anchor = anchor;
    return Positioned.fill(
      child: Flow(
        clipBehavior: Clip.none,
        delegate: _MenuLayout(
          animation: _curve,
          anchor: _anchor,
          gap: gap,
          minWidth: minWidth ?? _anchor.width,
          alignEnd: alignEnd,
        ),
        children: [
          TapRegion(
            groupId: info.tapRegionGroupId,
            onTapOutside: (_) => hideMenu(),
            // A closing menu must not catch clicks anymore.
            child: IgnorePointer(
              ignoring: !isMenuOpen,
              child: FocusScope(
                node: _menuFocus,
                onKeyEvent: _onKey,
                child: Material(
                  color: colors.surfaceContainer,
                  elevation: 3,
                  shadowColor: colors.shadow,
                  borderRadius: Corners.medium,
                  clipBehavior: Clip.antiAlias,
                  child: child,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Places a menu next to its anchor, and scales and fades it with [animation] without building or measuring it again.
class _MenuLayout extends FlowDelegate {
  _MenuLayout({
    required this.animation,
    required this.anchor,
    required this.gap,
    required this.minWidth,
    required this.alignEnd,
  }) : super(repaint: animation);

  /// Kept free to the edges of the window.
  static const _margin = 8.0;

  final Animation<double> animation;
  final Rect anchor;
  final double gap;
  final double minWidth;
  final bool alignEnd;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    final maxWidth = math.max(0.0, constraints.maxWidth - _margin * 2);
    return BoxConstraints(
      minWidth: math.min(minWidth, maxWidth),
      maxWidth: maxWidth,
      maxHeight: math.max(0, constraints.maxHeight - _margin * 2),
    );
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final room = context.size;
    final size = context.getChildSize(0)!;
    final toLeft = alignEnd || anchor.left + size.width + _margin > room.width;
    final above = anchor.top - gap - size.height;
    final up = anchor.bottom + gap + size.height + _margin > room.height && above >= _margin;
    double fit(double value, double size, double room) =>
        value.clamp(_margin, math.max(_margin, room - size - _margin)).toDouble();
    final left = fit(toLeft ? anchor.right - size.width : anchor.left, size.width, room.width);
    final top = fit(up ? above : anchor.bottom + gap, size.height, room.height);

    // The point of the menu closest to the middle of the button, or the pointer, stays in place.
    final scale = lerpDouble(0.92, 1, animation.value)!;
    final x = (anchor.center.dx - left).clamp(0.0, size.width);
    final y = up ? size.height : 0.0;
    context.paintChild(
      0,
      opacity: animation.value.clamp(0.0, 1.0),
      transform: Matrix4.translationValues(left + x * (1 - scale), top + y * (1 - scale), 0)
        ..scaleByDouble(scale, scale, 1, 1),
    );
  }

  @override
  bool shouldRelayout(_MenuLayout old) => minWidth != old.minWidth;

  @override
  bool shouldRepaint(_MenuLayout old) =>
      animation != old.animation || anchor != old.anchor || gap != old.gap || alignEnd != old.alignEnd;
}

/// A button that opens a menu or a panel under it.
class PopupAnchor extends StatefulWidget {
  /// A list of [MenuRow]s, [PopupContent]s and the like. It scrolls when it gets too tall.
  PopupAnchor({
    super.key,
    required List<Widget> children,
    required this.builder,
    this.alignEnd = false,
    this.matchWidth = false,
  }) : panel = MenuList(children: children);

  /// A panel that takes care of its size and scrolling itself.
  const PopupAnchor.panel({
    super.key,
    required this.panel,
    required this.builder,
    this.alignEnd = false,
    this.matchWidth = false,
  });

  final Widget panel;

  /// Builds the button. toggle opens the panel, or closes it if it is open.
  final Widget Function(BuildContext context, bool open, VoidCallback toggle) builder;

  /// Lines up the right edges of panel and button instead of the left ones.
  final bool alignEnd;

  /// Makes the panel at least as wide as the button.
  final bool matchWidth;

  @override
  State<PopupAnchor> createState() => _PopupAnchorState();
}

class _PopupAnchorState extends State<PopupAnchor> with SingleTickerProviderStateMixin, MenuHost {
  @override
  Widget build(BuildContext context) => RawMenuAnchor(
    controller: menu,
    onOpenRequested: handleMenuOpen,
    onCloseRequested: handleMenuClose,
    overlayBuilder: (context, info) => buildMenu(
      info,
      anchor: info.anchorRect,
      gap: 4,
      minWidth: widget.matchWidth ? null : 0,
      alignEnd: widget.alignEnd,
      child: widget.panel,
    ),
    builder: (context, _, _) => widget.builder(context, isMenuOpen, () => isMenuOpen ? hideMenu() : showMenuAt()),
  );
}

/// The content of a menu: as wide as its widest child, and scrolling when it gets too tall.
class MenuList extends StatefulWidget {
  const MenuList({super.key, required this.children, this.maxHeight = 480});

  final List<Widget> children;
  final double maxHeight;

  @override
  State<MenuList> createState() => _MenuListState();
}

class _MenuListState extends State<MenuList> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: widget.maxHeight),
    child: IntrinsicWidth(
      child: SmoothScrollbar(
        controller: _scroll,
        builder: (context, behavior) => ScrollConfiguration(
          behavior: behavior,
          // Not a ListView: the menu measures its content, which lazy lists don't support.
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
          ),
        ),
      ),
    ),
  );
}

/// Something to choose in a menu. Choosing it closes the menu.
class MenuChoice extends StatefulWidget {
  const MenuChoice({super.key, required this.onSelected, required this.child, this.selected = false});

  /// Null if it can't be chosen.
  final VoidCallback? onSelected;

  /// Marks the current choice, and scrolls to it when the menu opens.
  final bool selected;
  final Widget child;

  @override
  State<MenuChoice> createState() => _MenuChoiceState();
}

class _MenuChoiceState extends State<MenuChoice> {
  @override
  void initState() {
    super.initState();
    if (!widget.selected) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5);
    });
  }

  void _choose() {
    MenuController.maybeOf(context)?.close();
    // Runs once the focus is back where it was, so a dialog opened by the choice keeps its own focus.
    final onSelected = widget.onSelected!;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSelected());
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = widget.onSelected != null;
    final ink = widget.selected ? colors.onSecondaryContainer : colors.onSurface;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      child: Material(
        // Under the effects of the row, unlike a colored box inside it.
        color: widget.selected ? colors.secondaryContainer : Colors.transparent,
        child: InkWell(
          onTap: enabled ? _choose : null,
          overlayColor: WidgetStateProperty.resolveWith(
            (states) => switch (states) {
              _ when states.contains(WidgetState.pressed) || states.contains(WidgetState.focused) => ink.withValues(
                alpha: 0.10,
              ),
              _ when states.contains(WidgetState.hovered) => ink.withValues(alpha: 0.08),
              _ => Colors.transparent,
            },
          ),
          child: enabled ? widget.child : Opacity(opacity: 0.38, child: widget.child),
        ),
      ),
    );
  }
}

/// A line of text to choose in a menu.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.label,
    required this.onSelected,
    this.icon,
    this.shortcut,
    this.selected,
    this.destructive = false,
  });

  final IconData? icon;
  final String label;

  /// The key that does the same without the menu, e.g. "F2".
  final String? shortcut;

  /// Whether this is the current choice, marked with a check. Null in a menu of actions, which needs no room for it.
  final bool? selected;

  /// Drawn in the error color (deleting).
  final bool destructive;
  final VoidCallback? onSelected;

  /// Of an action, and of one of several choices.
  static const _actionHeight = 40.0;
  static const _choiceHeight = 48.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = destructive
        ? colors.error
        : selected ?? false
        ? colors.onSecondaryContainer
        : null;
    return MenuChoice(
      onSelected: onSelected,
      selected: selected ?? false,
      child: SizedBox(
        height: selected == null ? _actionHeight : _choiceHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            spacing: 12,
            children: [
              if (icon case final icon?) Icon(icon, size: 20, color: color ?? colors.onSurfaceVariant),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color ?? colors.onSurface),
                ),
              ),
              if (shortcut case final shortcut?)
                Text(shortcut, style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
              if (selected case final selected?) Icon(selected ? Icons.check : null, size: 18, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
