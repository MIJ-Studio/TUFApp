import 'package:material_ui/material_ui.dart';

import 'menu.dart';

/// One line of a [ContextMenuHost] menu: an action, a title or a divider.
sealed class ContextMenuEntry {
  const ContextMenuEntry();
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
}

/// Small text saying what the menu acts on ("3 selected").
class ContextMenuTitle extends ContextMenuEntry {
  const ContextMenuTitle(this.text);

  final String text;
}

class ContextMenuDivider extends ContextMenuEntry {
  const ContextMenuDivider();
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

  static ContextMenuHostState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<ContextMenuHostState>();

  @override
  State<ContextMenuHost> createState() => ContextMenuHostState();
}

class ContextMenuHostState extends State<ContextMenuHost> with SingleTickerProviderStateMixin, MenuHost {
  static const _width = 256.0;

  List<ContextMenuEntry> _entries = const [];
  bool _alignEnd = false;

  /// The button that opened the menu, and when the menu was last closed. Pressing the button again closes the menu
  /// (it is a press outside), and that same click must not open it again.
  Object? _button;
  DateTime _closedAt = DateTime(0);

  bool get isOpen => menu.isOpen;

  /// Opens the menu with its corner at [globalPosition], or with its right edge there if [alignEnd].
  /// [button] identifies the button that opens it, so clicking it again closes the menu.
  void show(Offset globalPosition, List<ContextMenuEntry> entries, {bool alignEnd = false, Object? button}) {
    final justClosed = DateTime.now().difference(_closedAt) < const Duration(milliseconds: 400);
    if (button != null && button == _button && justClosed) {
      _button = null;
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    setState(() {
      _entries = entries;
      _alignEnd = alignEnd;
      _button = button;
    });
    showMenuAt(box.globalToLocal(globalPosition));
  }

  void hide() => hideMenu();

  @override
  void handleMenuClose(VoidCallback hideOverlay) {
    if (isMenuOpen) _closedAt = DateTime.now();
    super.handleMenuClose(hideOverlay);
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.passthrough,
    children: [
      NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          if (isOpen) hide();
          return false;
        },
        child: widget.child,
      ),
      // Only marks where the menu is measured from; clicks go to the page.
      Positioned.fill(
        child: IgnorePointer(
          child: RawMenuAnchor(
            controller: menu,
            onOpenRequested: handleMenuOpen,
            onCloseRequested: handleMenuClose,
            overlayBuilder: (context, info) => buildMenu(
              info,
              anchor: (info.anchorRect.topLeft + (info.position ?? Offset.zero)) & Size.zero,
              minWidth: _width,
              alignEnd: _alignEnd,
              child: SizedBox(
                width: _width,
                child: MenuList(
                  // As tall as the window allows.
                  maxHeight: double.infinity,
                  children: [
                    for (final entry in _entries)
                      switch (entry) {
                        ContextMenuAction() => MenuRow(
                          icon: entry.icon,
                          label: entry.label,
                          shortcut: entry.shortcut,
                          destructive: entry.destructive,
                          onSelected: entry.onSelected,
                        ),
                        ContextMenuTitle(:final text) => _TitleRow(text: text),
                        ContextMenuDivider() => const Divider(height: 9),
                      },
                  ],
                ),
              ),
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    ],
  );
}

class _TitleRow extends StatelessWidget {
  const _TitleRow({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}
