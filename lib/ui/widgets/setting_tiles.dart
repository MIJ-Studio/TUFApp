import 'package:material_ui/material_ui.dart';

/// A titled group of [SettingTile]s, one connected tile each (the grouped list of Material 3 Expressive).
class TileGroup extends StatelessWidget {
  const TileGroup({super.key, required this.title, required this.tiles});

  final String title;
  final List<Widget> tiles;

  static const _outer = Radius.circular(16);
  static const _inner = Radius.circular(4);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
          child: Text(title, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
        ),
        for (final (index, tile) in tiles.indexed)
          Padding(
            padding: EdgeInsets.only(top: index == 0 ? 0 : 2),
            child: Material(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.vertical(
                top: index == 0 ? _outer : _inner,
                bottom: index == tiles.length - 1 ? _outer : _inner,
              ),
              clipBehavior: Clip.antiAlias,
              child: tile,
            ),
          ),
      ],
    );
  }
}

/// What a setting is, its current value or a short explanation in one line, and the control that changes it.
class SettingTile extends StatelessWidget {
  const SettingTile({super.key, required this.icon, required this.title, this.detail, required this.control});

  /// Every tile is this high, with or without a [detail].
  static const height = 72.0;

  final IconData icon;
  final String title;
  final Widget? detail;
  final Widget control;

  @override
  Widget build(BuildContext context) =>
      ListTile(minTileHeight: height, leading: Icon(icon), title: Text(title), subtitle: detail, trailing: control);
}
