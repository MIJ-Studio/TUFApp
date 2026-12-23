import 'package:flutter/services.dart';

/// What the app can do with its window (windows/runner/flutter_window.cpp).
abstract final class AppWindow {
  static const _channel = MethodChannel('tufapp/window');

  /// Covers the whole monitor, without a title bar.
  static Future<void> setFullScreen(bool on) => _call('setFullScreen', on);

  /// Fills the taskbar button up to [percent] (0-100); null removes the bar.
  static Future<void> setProgress(int? percent) => _call('setProgress', percent ?? -1);

  static Future<void> _call(String method, Object argument) async {
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on MissingPluginException {
      // No window (tests).
    }
  }
}
