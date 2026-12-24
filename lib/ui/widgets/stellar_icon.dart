import 'package:material_ui/material_ui.dart';

import 'hover_tip.dart';

/// Icon next to the name of a TUFStellar supporter. [variant] is the one they picked (1–3).
class StellarIcon extends StatelessWidget {
  const StellarIcon(this.variant, {super.key, required this.size});

  final int variant;
  final double size;

  @override
  Widget build(BuildContext context) => HoverTip(
    message: 'TUFStellar',
    child: Image.asset(
      'assets/stellar/$variant.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: 'TUFStellar',
    ),
  );
}
