import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/models/pass.dart';
import 'labels.dart';
import '../theme.dart';

/// Judgement colors. Early and late sides share colors, getting greener toward the center (same layout as the website).
abstract final class JudgementColors {
  static const perfect = SignalColors.good;
  static const near = SignalColors.gold;
  static const far = SignalColors.orange;
  static const worst = SignalColors.bad;

  /// Center Perfect of X-Perfect passes, white to stand apart from Perfect−/Perfect+ (green).
  static const xPerfect = Color(0xFFFFFFFF);

  /// Gold for pure perfect (100% accuracy), unified with WF / WF PP highlights.
  static const purePerfect = SignalColors.gold;

  /// Platinum for special values like the accuracy of a pure X-Perfect.
  static const platinum = Color(0xFFE6EEF6);
  static const platinumGlow = Color(0xFFA8CCE8);

  static Color of(Judgement judgement, {required bool xPerfect}) => switch (judgement) {
    Judgement.tooEarly || Judgement.tooLate => worst,
    Judgement.early || Judgement.late => far,
    Judgement.earlyPerfect || Judgement.latePerfect => near,
    Judgement.perfectMinus || Judgement.perfectBand || Judgement.perfectPlus => perfect,
    Judgement.perfect => xPerfect ? JudgementColors.xPerfect : perfect,
  };
}

/// A flag shown on a pass row or detail card.
typedef PassFlag = ({String label, String? tip, Color? color});

/// Flags on a pass (same order and names as the website's PassFlags):
/// world's first, auto-submitted, key count, hold setting, game version, X-Perfect.
/// Like the website, only WF and WF PP are highlighted in gold; the rest stay neutral.
List<PassFlag> passFlags(LevelPass pass) => [
  if (pass.isWorldsFirst) (label: 'WF', tip: l10n.worldsFirstClearBadge, color: SignalColors.gold),
  if (pass.isWorldsFirstPP) (label: 'WF PP', tip: l10n.worldsFirstPurePerfect, color: SignalColors.gold),
  if (pass.isAutoSubmitted) (label: l10n.autoSubmitted, tip: null, color: null),
  if (pass.keyCountLabel case final keys?) (label: keys, tip: null, color: null),
  if (pass.isNoHoldTap) (label: l10n.noHold, tip: l10n.altHoldOption, color: null),
  if (pass.era == AdofaiEra.v2) (label: 'v2', tip: l10n.beforeTheEngineChange, color: null),
  if (pass.era == AdofaiEra.pre340) (label: '<3.4.0', tip: l10n.beforeXPerfectUp, color: null),
  if (pass.isXPerfectMode) (label: 'X-Perfect', tip: null, color: null),
];

/// One flag. Shows its description on hover if it has one.
class PassFlagChip extends StatelessWidget {
  const PassFlagChip({super.key, required this.label, this.tip, this.color});

  final String label;
  final String? tip;
  final Color? color;

  @override
  Widget build(BuildContext context) => InfoChip(
    color: color,
    tip: tip,
    child: color == null
        ? Text(label)
        : Text(
            label,
            style: TextStyle(shadows: [Shadow(color: color!.withValues(alpha: 0.45), blurRadius: 6)]),
          ),
  );
}

/// Ranked score contribution. Green is actually added, gray is what it could have added.
class ImpactChip extends StatelessWidget {
  const ImpactChip({super.key, required this.text, required this.positive});

  final String text;
  final bool positive;

  @override
  Widget build(BuildContext context) => InfoChip(
    label: text,
    color: positive ? JudgementColors.perfect : Theme.of(context).colorScheme.onSurfaceVariant,
    tip: positive ? l10n.whatThisPassAdds : l10n.doesntCountTowardThe,
  );
}
