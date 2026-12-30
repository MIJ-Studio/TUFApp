import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';
import '../../core/l10n.dart';
import '../pages/level_viewer_page.dart';
import 'common.dart';
import 'menu.dart';
import 'motion.dart';
import 'smooth_scroll.dart';
import 'pack_progress.dart';

/// App bar button for work in the background (downloads, pack downloads, changes to the whole library). It shows the
/// overall progress; clicking it lists what is running, waiting, finished and failed.
class ActivityButton extends StatelessWidget {
  const ActivityButton({super.key});

  static const _panelWidth = 420.0;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final (installs, packs, library) = (app.installs, app.packs, app.library);
    final colors = Theme.of(context).colorScheme;

    return PopupAnchor.panel(
      alignEnd: true,
      panel: const _ActivityPanel(),
      builder: (context, open, toggle) => ListenableBuilder(
        listenable: Listenable.merge([installs, packs, library]),
        builder: (context, _) {
          final download = packs.download;
          final busy = installs.activeCount > 0 || download != null || library.isMaintaining;
          final count = installs.activeCount + _waitingInPack(download);
          final failed = installs.failedCount;

          return AnimatedSize(
            duration: Motion.medium,
            curve: Motion.curve,
            alignment: Alignment.centerRight,
            child: FadeSwitcher(
              scale: true,
              child: !busy && installs.recent.isEmpty
                  ? const SizedBox.shrink(key: ValueKey('none'))
                  : Padding(
                      key: const ValueKey('activity'),
                      padding: const EdgeInsets.only(left: 8),
                      child: IconButton(
                        tooltip: busy ? l10n.showActivity : l10n.downloadHistory,
                        onPressed: toggle,
                        icon: Badge(
                          offset: const Offset(10, -8),
                          isLabelVisible: count > 0 || failed > 0,
                          label: Text('${count > 0 ? count : failed}'),
                          // Failures keep the badge's error color.
                          backgroundColor: count > 0 ? colors.primary : null,
                          textColor: count > 0 ? colors.onPrimary : null,
                          child: busy ? const _ProgressRing() : const Icon(Icons.download_done),
                        ),
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  /// Levels of a pack start a few at a time, so the ones still to come aren't among the running downloads yet.
  static int _waitingInPack(PackDownload? download) =>
      download == null ? 0 : download.total - download.finishedIds.length - download.runningIds.length;
}

/// A download arrow inside a ring that fills up with the overall progress.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final download = app.packs.download;
    final running = app.installs.runningJobs.toList();
    final downloading = app.installs.activeCount > 0 || download != null;

    return SizedBox.square(
      dimension: 24,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: !downloading
                ? switch (app.library.workProgress) {
                    final progress? when progress > 0 => SmoothProgress(
                      value: progress,
                      builder: (context, value) => CircularProgressIndicator(
                        value: value,
                        strokeWidth: 2.5,
                        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                      ),
                    ),
                    _ => const CircularProgressIndicator(strokeWidth: 2.5),
                  }
                : ListenableBuilder(
                    listenable: Listenable.merge([...running, ?download]),
                    builder: (context, _) => SmoothProgress(
                      value: app.downloadProgress ?? 1,
                      builder: (context, value) => CircularProgressIndicator(
                        value: value,
                        strokeWidth: 2.5,
                        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
          ),
          Icon(downloading ? Icons.arrow_downward : Icons.sync, size: 14),
        ],
      ),
    );
  }
}

class _ActivityPanel extends StatefulWidget {
  const _ActivityPanel();

  @override
  State<_ActivityPanel> createState() => _ActivityPanelState();
}

class _ActivityPanelState extends State<_ActivityPanel> {
  /// Updating a whole library can queue hundreds; the rest is only counted.
  static const _maxJobs = 30;

  static const _maxListHeight = 420.0;

  /// The heading, and the room menus keep above and below them.
  static const _aroundList = 52.0 + 16;

  final _scroll = SmoothScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    final installs = app.installs;

    return SizedBox(
      width: ActivityButton._panelWidth,
      child: ListenableBuilder(
        listenable: Listenable.merge([installs, app.packs, app.library]),
        builder: (context, _) {
          final download = app.packs.download;
          final maintenance = app.library.maintenanceProgress;
          final recent = installs.recent;
          final rows = [
            if (maintenance != null) _MaintenanceRow(text: maintenance, progress: app.library.workProgress),
            if (download != null) _PackRow(download: download),
            // Started in this order, so the waiting ones are at the end.
            for (final job in installs.jobs.take(_maxJobs)) _JobRow(key: ObjectKey(job), job: job),
            if (installs.activeCount > _maxJobs)
              Padding(
                padding: const EdgeInsets.fromLTRB(60, 4, 16, 8),
                child: Text(
                  l10n.andMoreLevels(installs.activeCount - _maxJobs),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            if (recent.isNotEmpty) const _RecentHeader(),
            for (final job in recent) _JobRow(key: ObjectKey(job), job: job),
          ];

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                child: SizedBox(
                  height: 40,
                  child: Row(
                    children: [
                      Expanded(child: Text(l10n.activityTitle, style: theme.textTheme.titleMedium)),
                      if (installs.activeCount > 0 || download != null)
                        TextButton(
                          onPressed: () {
                            // The pack first, or it would go on with its next level.
                            app.packs.cancelDownload();
                            installs.cancelAll();
                          },
                          child: Text(l10n.cancelAll),
                        ),
                    ],
                  ),
                ),
              ),
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  child: Text(
                    l10n.noActivity,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                )
              else
                ConstrainedBox(
                  // In a low window the list gets shorter, so the heading stays in place.
                  constraints: BoxConstraints(
                    maxHeight: min(_maxListHeight, MediaQuery.sizeOf(context).height - _aroundList),
                  ),
                  child: SmoothScrollbar(
                    controller: _scroll,
                    builder: (context, behavior) => ScrollConfiguration(
                      behavior: behavior,
                      // Not a ListView: menus measure their content, which lazy lists don't support.
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RecentHeader extends StatelessWidget {
  const _RecentHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final installs = AppScope.of(context).installs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              l10n.recentDownloads,
              style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          if (installs.failedCount > 0)
            TextButton(onPressed: installs.retryFailed, child: Text(l10n.retryAll)),
          TextButton(onPressed: installs.clearRecent, child: Text(l10n.clearHistory)),
        ],
      ),
    );
  }
}

/// An icon, a title, a progress bar while running, a line of details, and a button.
class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.leading,
    required this.title,
    required this.detail,
    this.detailColor,
    this.running = true,
    this.progress,
    this.onTap,
    this.action,
  });

  final Widget leading;
  final String title;
  final String detail;
  final Color? detailColor;

  /// Whether to show the bar.
  final bool running;

  /// Progress (0-1), or null while it is unknown.
  final double? progress;
  final VoidCallback? onTap;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
      child: Row(
        children: [
          SizedBox.square(dimension: 32, child: Center(child: leading)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
                if (running)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: switch (progress) {
                      null => const LinearProgressIndicator(),
                      final progress => SmoothProgress(
                        value: progress,
                        builder: (context, value) => LinearProgressIndicator(value: value),
                      ),
                    },
                  ),
                Text(
                  detail,
                  maxLines: running ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: detailColor ?? theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 40, child: action),
        ],
      ),
    );
    if (onTap == null) return content;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}

class _MaintenanceRow extends StatelessWidget {
  const _MaintenanceRow({required this.text, this.progress});

  final String text;
  final double? progress;

  @override
  Widget build(BuildContext context) =>
      _ActivityRow(leading: const Icon(Icons.sync), title: l10n.library, detail: text, progress: progress);
}

class _PackRow extends StatelessWidget {
  const _PackRow({required this.download});

  final PackDownload download;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return PackProgress(
      download: download,
      builder: (context, value, _) {
        final failed = download.failed > 0 ? l10n.failedCountSuffix(download.failed) : '';
        return _ActivityRow(
          leading: const Icon(Icons.inventory_2_outlined),
          title: download.label,
          detail: download.cancelled ? l10n.stopping : '${download.finishedIds.length}/${download.total}$failed',
          progress: value,
          onTap: () {
            MenuController.maybeOf(context)?.close();
            Navigator.of(context).popUntil((route) => route.isFirst);
            app.setPage(AppPage.packs);
            if (download.packId case final packId?) app.packs.openById(packId);
          },
          action: IconButton(
            tooltip: l10n.stop,
            style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
            onPressed: download.cancelled ? null : app.packs.cancelDownload,
            icon: const Icon(Icons.close),
          ),
        );
      },
    );
  }
}

class _JobRow extends StatelessWidget {
  const _JobRow({super.key, required this.job});

  final InstallJob job;

  /// e.g. "42%  ·  12.3 MB / 29.0 MB  ·  4.1 MB/s"
  String get _runningDetail {
    if (job.isCancelling || job.phase != InstallPhase.downloading) return job.shortText;
    final total = job.totalBytes;
    return [
      if (job.fraction != null) job.shortText,
      [formatBytes(job.bytesReceived), if (total != null) formatBytes(total)].join(' / '),
      if (job.speed case final speed?) '${formatBytes(speed.round())}/s',
    ].join('  ·  ');
  }

  String get _doneDetail => [
    job.isUpdate ? l10n.updateDone : l10n.downloaded,
    if (job.installedBytes case final size?) formatBytes(size),
  ].join('  ·  ');

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final level = job.level;
    final icon = level.difficulty?.icon ?? app.levels.catalog?.byId(level.diffId)?.icon;

    return ListenableBuilder(
      listenable: job,
      builder: (context, _) {
        final failed = job.phase == InstallPhase.failed;
        final running = !failed && job.phase != InstallPhase.done && job.phase != InstallPhase.cancelled;
        return _ActivityRow(
          leading: NetworkIcon(icon, size: 32),
          title: [level.song, if (level.artist.isNotEmpty) level.artist].join(' - '),
          detail: failed
              ? job.error ?? ''
              : running
              ? _runningDetail
              : _doneDetail,
          detailColor: failed ? Theme.of(context).colorScheme.error : null,
          running: running,
          progress: job.fraction,
          onTap: () {
            MenuController.maybeOf(context)?.close();
            LevelViewerPage.open(context, level);
          },
          action: _action(context, app, running: running, failed: failed),
        );
      },
    );
  }

  Widget? _action(BuildContext context, AppController app, {required bool running, required bool failed}) {
    if (running) {
      return IconButton(
        tooltip: l10n.cancel,
        style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
        onPressed: job.isCancelling ? null : job.cancel,
        icon: const Icon(Icons.close),
      );
    }
    if (failed) {
      return IconButton(
        tooltip: l10n.retry,
        style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
        onPressed: () => app.installs.retry(job),
        icon: const Icon(Icons.refresh),
      );
    }
    // Deleted since.
    if (app.library.library?.get(job.levelId) == null) return null;
    return IconButton(
      tooltip: l10n.showInLibrary,
      style: IconButton.styleFrom(sizeVariant: ButtonSizeVariant.xSmall),
      onPressed: () {
        MenuController.maybeOf(context)?.close();
        app.setPage(AppPage.library);
        app.library.reveal(job.levelId);
      },
      icon: const Icon(Icons.folder_open_outlined),
    );
  }
}
