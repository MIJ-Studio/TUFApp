import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../../core/models/facet.dart';
import '../../core/models/level_detail.dart';
import 'common.dart';
import 'hover_tip.dart';
import 'legacy_difficulty_icon.dart';
import 'motion.dart';
import '../theme.dart';

/// A piece of writing on a details page.
typedef Note = ({IconData icon, String title, String text});

/// A titled piece of writing on a details page (a player's comment). Long ones start folded.
class NoteCard extends StatelessWidget {
  const NoteCard({super.key, required this.icon, required this.title, required this.text});

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => _DetailCard(icon: icon, title: title, child: _FoldedText(text));
}

/// Writing about a level inside its banner. With several notes, their titles switch between them.
class NotePanel extends StatefulWidget {
  const NotePanel({super.key, required this.notes});

  final List<Note> notes;

  @override
  State<NotePanel> createState() => _NotePanelState();
}

class _NotePanelState extends State<NotePanel> {
  /// The panel is wide, so two lines already say a lot.
  static const _foldedLines = 2;

  int _selected = 0;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final notes = widget.notes;
    final selected = _selected.clamp(0, notes.length - 1);

    Widget title(Note note, Color color) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        Icon(note.icon, size: 18, color: color),
        Flexible(
          child: Text(
            note.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(color: color),
          ),
        ),
      ],
    );

    final style = theme.textTheme.bodyMedium;
    final text = notes[selected].text;
    const inset = 16.0;

    return Material(
      // See-through, so it still belongs to the picture behind it.
      color: colors.surfaceContainerHigh.withValues(alpha: 0.7),
      borderRadius: Corners.medium,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(notes.length == 1 ? inset : inset - 8, 8, 8, 4),
              child: SizedBox(
                height: 32,
                child: Row(
                  spacing: 4,
                  children: [
                    Expanded(
                      child: Row(
                        spacing: 4,
                        children: [
                          if (notes.length == 1)
                            Flexible(child: title(notes.single, colors.onSurface))
                          else
                            for (final (index, note) in notes.indexed)
                              Flexible(
                                child: Semantics(
                                  selected: index == selected,
                                  child: Material(
                                    color: index == selected ? colors.secondaryContainer : Colors.transparent,
                                    borderRadius: Corners.small,
                                    child: InkWell(
                                      borderRadius: Corners.small,
                                      onTap: () => setState(() {
                                        if (index != selected) _expanded = false;
                                        _selected = index;
                                      }),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        child: title(
                                          note,
                                          index == selected ? colors.onSecondaryContainer : colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                    if (_exceeds(context, text, style, _foldedLines, constraints.maxWidth - inset * 2))
                      _FoldButton(expanded: _expanded, onPressed: () => setState(() => _expanded = !_expanded)),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(inset, 0, inset, 12),
              child: Text(
                text,
                style: style,
                maxLines: _expanded ? null : _foldedLines,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether [text] needs more than [lines] lines at [width].
bool _exceeds(BuildContext context, String text, TextStyle? style, int lines, double width) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    maxLines: lines,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: width);
  final exceeds = painter.didExceedMaxLines;
  painter.dispose();
  return exceeds;
}

/// "Show more" and "Show less". Small, so it adds no empty space around the text.
class _FoldButton extends StatelessWidget {
  const _FoldButton({required this.expanded, required this.onPressed});

  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: onPressed,
    child: Text(expanded ? l10n.showLess : l10n.showMore),
  );
}

/// Text cut after a few lines until it is unfolded.
class _FoldedText extends StatefulWidget {
  const _FoldedText(this.text);

  final String text;

  @override
  State<_FoldedText> createState() => _FoldedTextState();
}

class _FoldedTextState extends State<_FoldedText> {
  static const _foldedLines = 4;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyMedium;
    return LayoutBuilder(
      builder: (context, constraints) {
        final long = _exceeds(context, widget.text, style, _foldedLines, constraints.maxWidth);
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
            if (long) _FoldButton(expanded: _expanded, onPressed: () => setState(() => _expanded = !_expanded)),
          ],
        );
      },
    );
  }
}

/// How a level's difficulty and curation changed over time, oldest first.
class LevelHistory extends StatelessWidget {
  const LevelHistory({super.key, required this.detail});

  final LevelDetail detail;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: 20,
    children: [
      if (detail.rerates.isNotEmpty)
        _Steps(
          title: l10n.rerateHistory,
          children: [
            for (final rerate in detail.rerates)
              _Step(
                from: _Rating(rating: rerate.from),
                to: _Rating(rating: rerate.to),
                date: rerate.date,
              ),
          ],
        ),
      if (detail.curationChanges.isNotEmpty)
        _Steps(
          title: l10n.curationHistory,
          children: [
            for (final change in detail.curationChanges)
              _Step(
                from: _Curations(ids: change.from),
                to: _Curations(ids: change.to),
                date: change.date,
              ),
          ],
        ),
    ],
  );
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

/// Titled changes, one per line.
class _Steps extends StatelessWidget {
  const _Steps({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 12,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      ...children,
    ],
  );
}

/// "before → after      date"
class _Step extends StatelessWidget {
  const _Step({required this.from, required this.to, required this.date});

  final Widget from;
  final Widget to;
  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Row(
      spacing: 8,
      children: [
        Expanded(
          // Many curations at once shrink instead of pushing the date out.
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                from,
                Icon(Icons.arrow_forward, size: 16, color: muted),
                to,
              ],
            ),
          ),
        ),
        if (date != null) Text(formatDate(date), style: theme.textTheme.bodySmall?.copyWith(color: muted)),
      ],
    );
  }
}

class _Rating extends StatelessWidget {
  const _Rating({required this.rating});

  final LevelRating rating;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final difficulty = AppScope.of(context).levels.catalog?.byId(rating.difficultyId);
    if (rating.legacy case final legacy?) return HoverTip(message: legacy, child: LegacyDifficultyIcon(legacy));

    final name = difficulty?.name ?? '#${rating.difficultyId}';
    final score = '${formatNumber(rating.baseScore > 0 ? rating.baseScore : difficulty?.baseScore ?? 0)} PP';
    return HoverTip(
      message: '$name · $score',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (difficulty?.icon != null)
            NetworkIcon(difficulty!.icon, size: 28)
          else
            Text(name, style: theme.textTheme.labelLarge),
          Text(score, style: theme.textTheme.labelMedium),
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
