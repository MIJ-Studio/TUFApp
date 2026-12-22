import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../core/models/level.dart';
import '../../core/models/pack.dart';
import '../pages/profile/profile_navigation.dart';
import 'hover_tip.dart';
import 'level_info_dialog.dart';
import 'slide_overflow.dart';

/// A person's name that opens their page. Inside a tappable card, tapping the name doesn't tap the card.
/// Looks like plain text until hovered or focused, then turns into an underlined link.
class NameLink extends StatefulWidget {
  const NameLink(this.name, {super.key, required this.onTap, this.style});

  final String name;

  /// Plain text if null (nobody to open).
  final VoidCallback? onTap;
  final TextStyle? style;

  @override
  State<NameLink> createState() => _NameLinkState();
}

class _NameLinkState extends State<NameLink> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return slidingText(widget.name, style: widget.style);

    final color = Theme.of(context).colorScheme.primary;
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    return InkWell(
      onTap: widget.onTap,
      onHover: (hovered) => setState(() => _hovered = hovered),
      onFocusChange: (focused) => setState(() => _focused = focused),
      // The text itself shows the state.
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      child: slidingText(
        widget.name,
        style: _hovered || _focused
            ? style.copyWith(color: color, decoration: TextDecoration.underline, decorationColor: color)
            : style,
      ),
    );
  }
}

/// A level's creators in the website's short form ("A & B | C"), each name opening that creator's page.
/// What stands for several people (a team, "2 more") opens the level info, which lists everyone.
class CreatorLinks extends StatelessWidget {
  const CreatorLinks({super.key, required this.level, this.style, this.fallback = ''});

  final Level level;
  final TextStyle? style;

  /// Shown when the level has no creator info.
  final String fallback;

  @override
  Widget build(BuildContext context) {
    final parts = level.creatorParts;
    if (parts.isEmpty) return slidingText(fallback, style: style);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final part in parts)
          NameLink(
            part.text,
            style: style,
            onTap: switch (part) {
              CreatorPart(:final creatorId?) => () => ProfileNavigation.openCreator(context, creatorId),
              CreatorPart(isGroup: true) when level.credits.isNotEmpty => () => LevelInfoDialog.show(context, level),
              _ => null,
            },
          ),
      ],
    );
  }
}

/// A pack owner's avatar and name, opening their player page.
class PackOwnerLink extends StatelessWidget {
  const PackOwnerLink({super.key, required this.owner, required this.avatar});

  final PackOwner? owner;
  final Widget avatar;

  @override
  Widget build(BuildContext context) {
    final owner = this.owner;
    final onTap = owner == null || !owner.hasAccount ? null : () => ProfileNavigation.openPackOwner(context, owner);
    return HoverTip(
      message: onTap == null ? '' : l10n.viewPlayerProfile,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          // The name already takes the focus and is what screen readers read.
          ExcludeFocus(
            child: ExcludeSemantics(
              child: InkWell(onTap: onTap, customBorder: const CircleBorder(), child: avatar),
            ),
          ),
          Flexible(
            child: SlideOverflow(
              child: NameLink(owner?.name ?? l10n.unknown, onTap: onTap, style: Theme.of(context).textTheme.bodyMedium),
            ),
          ),
        ],
      ),
    );
  }
}
