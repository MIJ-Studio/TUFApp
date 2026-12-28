import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/app_update.dart';
import '../../core/l10n.dart';
import '../theme.dart';
import 'motion.dart';
import 'smooth_scroll.dart';

/// App bar button that appears once a newer version of the app is out. While that is downloaded it shows how far it is.
class UpdateButton extends StatelessWidget {
  const UpdateButton({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = AppScope.of(context).updates;
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) => AnimatedSize(
        duration: Motion.medium,
        curve: Motion.curve,
        // Keep the right edge anchored next to the trailing app bar actions while the width changes.
        alignment: Alignment.centerRight,
        child: updates.phase == UpdatePhase.none
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(left: 8),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () => UpdateDialog.show(context),
                  icon: Icon(updates.phase == UpdatePhase.failed ? Icons.error_outline : Icons.upgrade, size: 18),
                  label: Text(
                    switch (updates.progress) {
                      final progress? => '${(progress * 100).round()}%',
                      null => l10n.appUpdate,
                    },
                    style: updates.progress == null
                        ? null
                        : const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ),
              ),
      ),
    );
  }
}

/// What is new, and the way to install it. Closing it doesn't stop a running update.
class UpdateDialog extends StatelessWidget {
  const UpdateDialog({super.key});

  static Future<void> show(BuildContext context) =>
      showDialog(context: context, builder: (context) => const UpdateDialog());

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final updates = app.updates;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final release = updates.release;
    if (release == null) return const SizedBox.shrink();
    final notes = release.notesIn(appLanguage);
    void openPage() => app.openLink(release.page);

    return ListenableBuilder(
      listenable: updates,
      // Stays the same while the progress changes.
      child: notes.isEmpty ? null : _Notes(notes),
      builder: (context, notes) {
        // Only a way out when the app can update itself, so it stays away from the main buttons.
        final pageAside = updates.canInstall && !updates.isRunning;
        return AlertDialog(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(l10n.appUpdateTitle(release.version)),
              Text(
                [
                  l10n.appUpdateCurrent(updates.currentVersion ?? '-'),
                  if (release.installer case final installer? when installer.bytes > 0) formatBytes(installer.bytes),
                ].join('  ·  '),
                style: muted,
              ),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                if (notes != null) Flexible(child: notes),
                if (updates.canInstall || updates.isRunning || updates.phase == UpdatePhase.failed)
                  _UpdateState(updates: updates),
              ],
            ),
          ),
          actionsAlignment: pageAside ? MainAxisAlignment.spaceBetween : MainAxisAlignment.end,
          actions: [
            if (pageAside)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.onSurfaceVariant),
                onPressed: openPage,
                child: Text(l10n.openDownloadPage),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (updates.phase == UpdatePhase.downloading || updates.phase == UpdatePhase.waiting)
                  TextButton(onPressed: updates.cancel, child: Text(l10n.cancel)),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    updates.isRunning
                        ? l10n.hide
                        : updates.canInstall
                        ? l10n.later
                        : l10n.close,
                  ),
                ),
                if (!updates.canInstall)
                  FilledButton(onPressed: openPage, child: Text(l10n.openDownloadPage))
                else if (!updates.isRunning)
                  FilledButton(
                    onPressed: updates.install,
                    child: Text(updates.phase == UpdatePhase.failed ? l10n.retry : l10n.update),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// The release notes in a box of their own, which scrolls if they are long.
class _Notes extends StatelessWidget {
  const _Notes(this.lines);

  final List<NoteLine> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium;

    Widget line(NoteLine line) => switch (line.kind) {
      NoteKind.heading => Semantics(header: true, child: Text(line.text, style: theme.textTheme.titleSmallEmphasized)),
      NoteKind.text => Text(line.text, style: body),
      // Further lines of an item start below its text, not below the dot.
      NoteKind.item => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          SelectionContainer.disabled(
            child: Text('•', style: body?.copyWith(color: theme.colorScheme.primary)),
          ),
          Expanded(child: Text(line.text, style: body)),
        ],
      ),
    };

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 360),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerLow, borderRadius: Corners.medium),
      child: ScrollbarTheme(
        // Clear of the round corners.
        data: ScrollbarTheme.of(context).copyWith(mainAxisMargin: 8, crossAxisMargin: 4),
        child: SmoothScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, note) in lines.indexed)
                    Padding(
                      padding: EdgeInsets.only(
                        top: switch (note.kind) {
                          _ when i == 0 => 0,
                          NoteKind.heading => 16,
                          NoteKind.item => 6,
                          NoteKind.text => 8,
                        },
                      ),
                      child: line(note),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What installing does, how far it is, or why it failed.
class _UpdateState extends StatelessWidget {
  const _UpdateState({required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant);
    final size = updates.release?.installer?.bytes ?? 0;
    final text = switch (updates.phase) {
      UpdatePhase.none || UpdatePhase.available => l10n.appUpdateRestarts,
      UpdatePhase.downloading => l10n.appUpdateDownloading,
      UpdatePhase.waiting => l10n.appUpdateWaiting,
      UpdatePhase.installing => l10n.appUpdateInstalling,
      UpdatePhase.failed => l10n.appUpdateFailed(updates.error ?? ''),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Expanded(
              child: Text(
                text,
                style: switch (updates.phase) {
                  UpdatePhase.failed => muted?.copyWith(color: colors.error),
                  _ when updates.isRunning => theme.textTheme.bodyMedium,
                  _ => muted,
                },
              ),
            ),
            if (updates.progress case final progress?)
              Text(
                [
                  '${(progress * 100).round()}%',
                  if (size > 0) '${formatBytes((progress * size).round())} / ${formatBytes(size)}',
                ].join('  ·  '),
                style: muted?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
              ),
          ],
        ),
        if (updates.isRunning) LinearProgressIndicator(value: updates.progress),
      ],
    );
  }
}
