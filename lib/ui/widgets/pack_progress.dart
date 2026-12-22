import 'package:material_ui/material_ui.dart';

import '../../app/controllers.dart';

/// Rebuilds as a pack download moves on, with the progress of all its levels or of some [levels] (a folder's).
class PackProgress extends StatelessWidget {
  const PackProgress({super.key, required this.download, this.levels, required this.builder});

  final PackDownload download;
  final List<int>? levels;

  /// [value] is 0 to 1; [running] are the levels being downloaded right now.
  final Widget Function(BuildContext context, double value, List<InstallJob> running) builder;

  @override
  Widget build(BuildContext context) {
    final installs = AppScope.of(context).installs;
    return ListenableBuilder(
      // A level's download job is created after the level starts, so the downloads list matters too.
      listenable: Listenable.merge([download, installs]),
      builder: (context, _) {
        final running = [
          for (final id in download.runningIds)
            if (levels?.contains(id) ?? true) ?installs.jobFor(id),
        ];
        return ListenableBuilder(
          listenable: Listenable.merge(running),
          builder: (context, _) =>
              builder(context, download.progress((id) => installs.jobFor(id)?.fraction ?? 0, levels: levels), running),
        );
      },
    );
  }
}
