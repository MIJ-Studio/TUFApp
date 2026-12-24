import 'package:material_ui/material_ui.dart';

/// The app's own icon. It is dark with see-through parts, so it always stands on a light tile.
class AppIcon extends StatelessWidget {
  const AppIcon({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primaryFixed,
        borderRadius: BorderRadius.circular(size / 4),
      ),
      child: Image.asset('assets/app_icon.png', filterQuality: FilterQuality.medium),
    ),
  );
}
