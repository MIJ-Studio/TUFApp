import 'package:flutter/foundation.dart';

/// How a page was left (sorting, filters, compact view, ...), as stored in the settings file.
/// Only choices that differ from the defaults are in it. Search text is never remembered.
typedef ViewState = Map<String, Object?>;

/// A page controller whose view is remembered between runs.
abstract interface class RemembersView implements Listenable {
  ViewState saveView();

  /// Applies a saved view. Values that no longer exist (removed difficulties, renamed sorts) are skipped.
  void restoreView(ViewState saved);
}

/// Reads saved values without trusting them: the file may be from another version or edited by hand.
extension ReadViewState on ViewState {
  bool flag(String key) => this[key] == true;

  T? choice<T extends Enum>(String key, List<T> values) => values.where((value) => value.name == this[key]).firstOrNull;

  Iterable<T> items<T>(String key) => switch (this[key]) {
    final List<Object?> list => list.whereType<T>(),
    _ => const [],
  };

  /// A slider range saved as the names at both ends, as positions in [names]. null if it isn't there anymore.
  (int, int)? range(String key, List<String> names) {
    final ends = items<String>(key).map(names.indexOf).toList();
    return ends.length == 2 && !ends.contains(-1) ? (ends[0], ends[1]) : null;
  }
}
