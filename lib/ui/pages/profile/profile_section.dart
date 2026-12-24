import 'package:material_ui/material_ui.dart';

import '../../../core/l10n.dart';
import '../../widgets/motion.dart';
import '../../widgets/page_layout.dart';
import '../../theme.dart';

/// One profile module: title on the left, buttons on the right, collapsible (like the level page's "Leaderboard").
class ProfileSection extends StatefulWidget {
  const ProfileSection({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing = const [],
    this.collapsible = true,
  });

  final String title;

  /// Dim text next to the title (a count, etc.).
  final String? subtitle;
  final Widget child;

  /// Buttons on the right of the title row.
  final List<Widget> trailing;
  final bool collapsible;

  @override
  State<ProfileSection> createState() => _ProfileSectionState();
}

class _ProfileSectionState extends State<ProfileSection> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(
        title: widget.title,
        subtitle: widget.subtitle,
        trailing: [
          ...widget.trailing,
          if (widget.collapsible)
            IconButton(
              tooltip: _expanded ? l10n.collapse : l10n.expand,
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: AnimatedRotation(
                turns: _expanded ? 0 : 0.5,
                duration: Motion.spring.duration,
                curve: Motion.spring,
                child: const Icon(Icons.expand_less),
              ),
            ),
        ],
      ),
      Reveal(visible: _expanded, child: widget.child),
    ],
  );
}

/// Small value box inside a module (same background as the judgement boxes on the pass page).
class ProfileTile extends StatelessWidget {
  const ProfileTile({super.key, required this.child, this.padding = const EdgeInsets.all(12), this.color});

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Instead of the usual gray.
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color ?? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: Corners.medium,
    ),
    child: child,
  );
}
