import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../app_shortcuts.dart';
import 'smooth_scroll.dart';

/// A page of tiles or text in one narrow column, opened over the main pages.
class TilePage extends StatefulWidget {
  TilePage({super.key, required this.title, required List<Widget> children})
    : loading = false,
      _top = 0,
      itemCount = children.length,
      itemBuilder = ((context, index) => children[index]);

  /// Only builds what is on screen, for long lists.
  const TilePage.builder({
    super.key,
    required this.title,
    this.loading = false,
    required this.itemCount,
    required this.itemBuilder,
  }) : _top = 8;

  final String title;
  final bool loading;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// Groups of tiles bring their own room above.
  final double _top;

  static const _maxWidth = 720.0;

  @override
  State<TilePage> createState() => _TilePageState();
}

class _TilePageState extends State<TilePage> {
  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PageCommandScope(
    commands: () => PageCommands(scroll: _scroll, searchable: false),
    child: Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: l10n.back,
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(widget.title),
      ),
      body: widget.loading
          ? const Center(child: CircularProgressIndicator())
          : SmoothScrollbar(
              controller: _scroll,
              toTopButton: true,
              builder: (context, behavior) => ScrollConfiguration(
                behavior: behavior,
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(24, widget._top, 24, 32),
                  itemCount: widget.itemCount,
                  itemBuilder: (context, index) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: TilePage._maxWidth),
                      child: SizedBox(width: double.infinity, child: widget.itemBuilder(context, index)),
                    ),
                  ),
                ),
              ),
            ),
    ),
  );
}

/// A group of [SettingTile]s, one connected tile each (the grouped list of Material 3 Expressive).
class TileGroup extends StatelessWidget {
  const TileGroup({super.key, this.title, required this.tiles});

  final String? title;
  final List<Widget> tiles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title case final title?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
          )
        else
          const SizedBox(height: 24),
        for (final (index, tile) in tiles.indexed)
          GroupedTile(first: index == 0, last: index == tiles.length - 1, child: tile),
      ],
    );
  }
}

/// One tile of a connected group, rounded where the group starts and ends.
class GroupedTile extends StatelessWidget {
  const GroupedTile({super.key, required this.first, required this.last, required this.child});

  final bool first;
  final bool last;
  final Widget child;

  static const _outer = Radius.circular(16);
  static const _inner = Radius.circular(4);

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 2),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.vertical(top: first ? _outer : _inner, bottom: last ? _outer : _inner),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}

/// What a setting is, its current value or a short explanation in one line, and the control that changes it.
/// With [onTap] the whole tile is a link.
class SettingTile extends StatelessWidget {
  const SettingTile({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    required this.control,
    this.onTap,
  });

  /// Every tile is this high, with or without a [detail].
  static const height = 72.0;

  final IconData icon;
  final String title;
  final Widget? detail;
  final Widget control;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minTileHeight: height,
    leading: Icon(icon),
    title: Text(title),
    subtitle: detail,
    trailing: control,
    onTap: onTap,
  );
}
