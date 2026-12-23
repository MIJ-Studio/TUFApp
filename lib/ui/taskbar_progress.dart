import 'dart:async';

import 'package:flutter/foundation.dart';

import '../app/controllers.dart';
import '../core/app_window.dart';

/// Shows the progress of work in the background on the app's taskbar button, so it can be followed from other windows.
class TaskbarProgress {
  TaskbarProgress(this._app) {
    _work.addListener(_onChanged);
  }

  /// A running download only tells its own listeners how far it is, and more often than such a small bar can show.
  static const _interval = Duration(milliseconds: 250);

  final AppController _app;
  late final _work = Listenable.merge([_app.installs, _app.packs, _app.library, _app.updates]);
  Timer? _timer;
  int? _shown;

  /// Never shows a change right away: when a level of a pack ends, it isn't among the downloads anymore just before the
  /// pack counts it, so the bar would jump back for a moment.
  void _onChanged() {
    if (_app.workProgress != null || _shown != null) _timer ??= Timer(_interval, _update);
  }

  void _update() {
    final progress = _app.workProgress;
    _timer = progress == null ? null : Timer(_interval, _update);
    final percent = progress == null ? null : (progress * 100).round();
    if (percent == _shown) return;
    _shown = percent;
    AppWindow.setProgress(percent);
  }

  void dispose() {
    _work.removeListener(_onChanged);
    _timer?.cancel();
  }
}
