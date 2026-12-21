import 'package:flutter/material.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/level_detail.dart';
import 'common.dart';
import 'hover_tip.dart';
import 'motion.dart';
import '../theme.dart';

/// A titled piece of writing on a details page (a curation's or creator's description, a player's comment).
/// Long ones start folded.
class NoteCard extends StatefulWidget {
  const NoteCard({super.key, required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  static const _foldedLines = 4;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium;
    return _DetailCard(
      icon: widget.icon,
      title: widget.title,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: DefaultTextStyle.of(context).style.merge(style)),
            maxLines: _foldedLines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final long = painter.didExceedMaxLines;
          painter.dispose();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              AnimatedSize(
                duration: Motion.medium,
                curve: Motion.curve,
                alignment: Alignment.topLeft,
                child: Text(
                  widget.text,
                  style: style,
                  maxLines: _expanded ? null : _foldedLines,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                ),
              ),
              if (long)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(_expanded ? l10n.showLess : l10n.showMore),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// How a level's difficulty and curation changed over time, oldest first.
class LevelHistoryCards extends StatelessWidget {
  const LevelHistoryCards({super.key, required this.detail});

  final LevelDetail detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      if (detail.rerates.isNotEmpty)
        _DetailCard(
          icon: Icons.history,
          title: l10n.rerateHistory,
          child: _Steps(
            children: [
              for (final rerate in detail.rerates)
                _Step(
                  from: _Rating(rating: rerate.from, showScore: _scoreMatters(rerate)),
                  to: _Rating(rating: rerate.to, showScore: _scoreMatters(rerate)),
                  date: rerate.date,
                ),
            ],
          ),
        ),
      if (detail.curationChanges.isNotEmpty)
        _DetailCard(
          icon: Icons.history,
          title: l10n.curationHistory,
          child: _Steps(
            children: [
              for (final change in detail.curationChanges)
                _Step(
                  from: _Curations(ids: change.from),
                  to: _Curations(ids: change.to),
                  date: change.date,
                ),
            ],
          ),
        ),
    ],
  );

  /// The base score is written out when it was set for this level; otherwise the difficulty already tells it.
  static bool _scoreMatters(LevelRerate rerate) => rerate.from.baseScore > 0 || rerate.to.baseScore > 0;
}

class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.icon, required this.title, required this.child});

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              spacing: 8,
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
                Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
              ],
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// Changes in a line that wraps, since most levels have only one or two.
class _Steps extends StatelessWidget {
  const _Steps({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 12, runSpacing: 12, children: children);
}

/// "before → after, date"
class _Step extends StatelessWidget {
  const _Step({required this.from, required this.to, required this.date});

  final Widget from;
  final Widget to;
  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: Corners.medium,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          from,
          Icon(Icons.arrow_forward, size: 16, color: muted),
          to,
          if (date != null) ...[
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                formatDate(date),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Rating extends StatelessWidget {
  const _Rating({required this.rating, required this.showScore});

  final LevelRating rating;
  final bool showScore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final difficulty = AppScope.of(context).levels.catalog?.byId(rating.difficultyId);
    final name = rating.legacy ?? difficulty?.name ?? '#${rating.difficultyId}';
    final score = '${formatNumber(rating.baseScore > 0 ? rating.baseScore : difficulty?.baseScore ?? 0)} PP';
    return HoverTip(
      message: rating.legacy == null ? '$name · $score' : name,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (rating.legacy == null && difficulty?.icon != null)
            NetworkIcon(difficulty!.icon, size: 28)
          else
            Text(name, style: theme.textTheme.labelLarge),
          if (showScore) Text(score, style: theme.textTheme.labelMedium),
        ],
      ),
    );
  }
}

class _Curations extends StatelessWidget {
  const _Curations({required this.ids});

  final List<int> ids;

  @override
  Widget build(BuildContext context) {
    final types = AppScope.of(context).levels.curationCatalog?.resolve(ids) ?? const <FacetItem>[];
    // Types deleted since are unknown to the app; with none left there is only "none" to show.
    if (types.isEmpty) return Text(l10n.noCuration, style: Theme.of(context).textTheme.labelLarge);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final type in types)
          HoverTip(message: type.name, child: type.icon == null ? Text(type.name) : NetworkIcon(type.icon, size: 28)),
      ],
    );
  }
}
