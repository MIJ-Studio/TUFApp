import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'smooth_scroll.dart';
import '../theme.dart';

/// One line of a [ContextMenuHost] menu: an action, a title or a divider.
sealed class ContextMenuEntry {
  const ContextMenuEntry();

  double get height;
}

class ContextMenuAction extends ContextMenuEntry {
  const ContextMenuAction({
    required this.icon,
    required this.label,
    required this.onSelected,
    this.shortcut,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onSelected;

  /// The key that does the same without the menu, e.g. "F2".
  final String? shortcut;

  /// Drawn in the error color (deleting).
  final bool destructive;

  @override
  double get height => 40;
}

/// Small text saying what the menu acts on ("3 selected").
class ContextMenuTitle extends ContextMenuEntry {
  const ContextMenuTitle(this.text);

  final String text;

  @override
  double get height => 32;
}

class ContextMenuDivider extends ContextMenuEntry {
  const ContextMenuDivider();

  @override
  double get height => 9;
}

/// Shows context menus over [child], like the ones in Explorer.
///
/// Unlike [showMenu], the menu doesn't cover the page with a barrier: a click elsewhere closes it and still does what
/// it normally does, so right-clicking another item moves the menu there at once. Positions stay right when the UI is
/// zoomed. ↑/↓ move through the menu, Enter picks, and Esc closes it.
class ContextMenuHost extends StatefulWidget {
  const ContextMenuHost({super.key, required this.child});

  final Widget child;

  static ContextMenuHostState of(BuildContext context) => context.findAncestorStateOfType<ContextMenuHostState>()!;

  @override
  State<ContextMenuHost> createState() => ContextMenuHostState();
}

class ContextMenuHostState extends State<ContextMenuHost> with SingleTickerProviderStateMixin {
  static const _width = 256.0;
  static const _padding = 8.0;
  static const _margin = 8.0;

  final _menu = MenuController();
  final _panelFocus = FocusScopeNode(
    debugLabel: 'context menu',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  final _scroll = SmoothScrollController();
  late final AnimationController _animation;
  late final CurvedAnimation _curve;

  List<ContextMenuEntry> _entries = const [];
  bool _alignEnd = false;

  /// What had the focus before the menu opened; it gets it back.
  FocusNode? _previousFocus;

  /// The button that opened the menu, and when the menu was last closed. Pressing the button again closes the menu
  /// (it is a press outside), and that same click must not open it again.
  Object? _button;
  DateTime _closedAt = DateTime(0);

  /// False once the page is in the background, where animations stand still.
  bool _onScreen = true;

  bool get isOpen => _menu.isOpen;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: Motion.fast, reverseDuration: Durations.short2);
    _curve = CurvedAnimation(parent: _animation, curve: Motion.enter, reverseCurve: Motion.exitReversed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScreen = TickerMode.valuesOf(context).enabled;
    // Another tab was opened. The menu may be closing already, because of the click on that tab.
    if (!_onScreen && isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _menu.close();
      });
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _animation.dispose();
    _scroll.dispose();
    _panelFocus.dispose();
    super.dispose();
  }

  /// Opens the menu with its corner at [globalPosition], or with its right edge there if [alignEnd].
  /// [button] identifies the button that opens it, so clicking it again closes the menu.
  void show(Offset globalPosition, List<ContextMenuEntry> entries, {bool alignEnd = false, Object? button}) {
    final justClosed = DateTime.now().difference(_closedAt) < const Duration(milliseconds: 400);
    if (button != null && button == _button && justClosed) {
      _button = null;
      return;
    }
    FocusManager.instance.applyFocusChangesIfNeeded();
    if (!_panelFocus.hasFocus) _previousFocus = FocusManager.instance.primaryFocus;
    final box = context.findRenderObject()! as RenderBox;
    setState(() {
      _entries = entries;
      _alignEnd = alignEnd;
      _button = button;
    });
    _menu.open(position: box.globalToLocal(globalPosition));
  }

  void hide() {
    if (isOpen) _menu.close();
  }

  void _onOpen(Offset? position, VoidCallback showOverlay) {
    showOverlay();
    _animation.forward(from: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isOpen) _panelFocus.requestFocus();
    });
  }

  void _onClose(VoidCallback hideOverlay) {
    // In the background the animation would never finish, and the menu would stay over the other pages.
    if (_onScreen && _animation.status == AnimationStatus.reverse) return;
    _closedAt = DateTime.now();
    if (_panelFocus.hasFocus && (_previousFocus?.context?.mounted ?? false)) _previousFocus!.requestFocus();
    _previousFocus = null;
    if (_onScreen) {
      _animation.reverse().whenComplete(hideOverlay);
    } else {
      _animation.value = 0;
      hideOverlay();
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _panelFocus.nextFocus();
      case LogicalKeyboardKey.arrowUp:
        _panelFocus.previousFocus();
      case LogicalKeyboardKey.escape:
        hide();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      widget.child,
      // Only marks where the menu is measured from; clicks go to the page.
      Positioned.fill(
        child: IgnorePointer(
          child: RawMenuAnchor(
            controller: _menu,
            onOpenRequested: _onOpen,
            onCloseRequested: _onClose,
            overlayBuilder: _buildMenu,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ],
  );

  Widget _buildMenu(BuildContext context, RawMenuOverlayInfo info) {
    final colors = Theme.of(context).colorScheme;
    final corner = info.anchorRect.topLeft + (info.position ?? Offset.zero);
    final room = info.overlaySize;
    final height = math.min(
      _entries.fold(_padding * 2, (sum, entry) => sum + entry.height),
      math.max(0.0, room.height - _margin * 2),
    );

    // Opens down and to the right of the pointer, or to the other side where there is no room.
    final toLeft = _alignEnd || corner.dx + _width + _margin > room.width;
    final up = corner.dy + height + _margin > room.height && corner.dy - height >= _margin;
    double fit(double value, double size, double room) =>
        value.clamp(_margin, math.max(_margin, room - size - _margin)).toDouble();

    return Positioned(
      left: fit(toLeft ? corner.dx - _width : corner.dx, _width, room.width),
      top: fit(up ? corner.dy - height : corner.dy, height, room.height),
      width: _width,
      height: height,
      child: TapRegion(
        onTapOutside: (_) => hide(),
        child: AnimatedBuilder(
          animation: _animation,
          // A closing menu must not catch clicks anymore.
          builder: (context, child) =>
              IgnorePointer(ignoring: _animation.status == AnimationStatus.reverse, child: child),
          child: FadeTransition(
            opacity: _curve,
            child: ScaleTransition(
              scale: Tween(begin: 0.92, end: 1.0).animate(_curve),
              // Grows out of the pointer.
              alignment: Alignment(toLeft ? 1 : -1, up ? 1 : -1),
              child: FocusScope(
                node: _panelFocus,
                onKeyEvent: _onKey,
                child: Material(
                  color: colors.surfaceContainerHigh,
                  elevation: 3,
                  shadowColor: colors.shadow,
                  borderRadius: Corners.medium,
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(vertical: _padding),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final entry in _entries)
                          SizedBox(
                            height: entry.height,
                            child: switch (entry) {
                              ContextMenuAction() => _ActionRow(action: entry, onClose: hide),
                              ContextMenuTitle(:final text) => _TitleRow(text: text),
                              ContextMenuDivider() => const Divider(height: 9),
                            },
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({required this.action, required this.onClose});

  final ContextMenuAction action;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Semantics(
      button: true,
      child: InkWell(
        onTap: () {
          onClose();
          // Runs once the focus is back where it was, so a dialog opened by the action keeps its own focus.
          WidgetsBinding.instance.addPostFrameCallback((_) => action.onSelected());
          WidgetsBinding.instance.scheduleFrame();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(action.icon, size: 20, color: action.destructive ? colors.error : colors.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: action.destructive ? colors.error : colors.onSurface,
                  ),
                ),
              ),
              if (action.shortcut case final shortcut?) ...[
                const SizedBox(width: 12),
                Text(shortcut, style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
