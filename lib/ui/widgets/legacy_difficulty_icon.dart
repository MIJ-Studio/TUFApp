import 'package:material_ui/material_ui.dart';

/// The icon of a numeric difficulty from before PGU ("21.1+"). TUF has no pictures for these; the website draws them
/// the same way.
class LegacyDifficultyIcon extends StatelessWidget {
  const LegacyDifficultyIcon(this.value, {super.key, this.size = 28});

  final String value;
  final double size;

  /// Same colors as the website's LegacyDiffIcon.
  static const _colors = {
    '20': Color(0xFF431210),
    '20+': Color(0xFF41181F),
    '20.1': Color(0xFF3E1D2C),
    '20.1+': Color(0xFF3A213A),
    '20.2': Color(0xFF36264D),
    '20.2+': Color(0xFF32275A),
    '20.3': Color(0xFF2F2865),
    '20.3+': Color(0xFF2C296F),
    '20.4': Color(0xFF28297C),
    '20.4+': Color(0xFF242886),
    '20.5': Color(0xFF21288E),
    '20.5+': Color(0xFF202795),
    '20.6': Color(0xFF1E269D),
    '20.6+': Color(0xFF1D24A1),
    '20.7': Color(0xFF1F23A2),
    '20.7+': Color(0xFF231F9C),
    '20.8': Color(0xFF28138F),
    '20.8+': Color(0xFF2B0E81),
    '20.9': Color(0xFF2C0A75),
    '20.9+': Color(0xFF2E086C),
    '21': Color(0xFF2F0565),
    '21+': Color(0xFF30045A),
    '21.1': Color(0xFF320355),
    '21.1+': Color(0xFF390F58),
    '21.2': Color(0xFF451F65),
    '21.2+': Color(0xFF53337A),
    '21.3': Color(0xFF55377D),
    '21.3+': Color(0xFF280000),
    'Epic': Color(0xFF572C02),
  };

  /// The color for [value], or null for one the website has none for. "21.0" is the same difficulty as "21".
  static Color? colorOf(String value) => _colors[value.replaceFirst('.0', '')];

  @override
  Widget build(BuildContext context) {
    final color = colorOf(value) ?? Theme.of(context).colorScheme.surfaceContainerHighest;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(2),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        // The darkest ones would disappear in a dark card.
        border: Border.all(color: Color.lerp(color, Colors.white, 0.25)!),
      ),
      // Long ones like "20.4+" shrink to fit.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          value,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(fontSize: size * 0.43, height: 1, fontWeight: FontWeight.w600, color: Colors.white),
        ),
      ),
    );
  }
}
