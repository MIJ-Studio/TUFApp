import 'package:flutter/services.dart';

/// The app's window and program file (windows/runner/flutter_window.cpp).
abstract final class AppWindow {
  static const _channel = MethodChannel('tufapp/window');

  /// Covers the whole monitor, without a title bar.
  static Future<void> setFullScreen(bool on) => _call('setFullScreen', on);

  /// Fills the taskbar button up to [percent] (0-100); null removes the bar.
  static Future<void> setProgress(int? percent) => _call('setProgress', percent ?? -1);

  /// The version in pubspec.yaml, e.g. "1.0.0", or null in tests.
  static Future<String?> version() async => (await _call<String>('getVersion'))?.split('+').first;

  /// The window's handle, for another program to close it.
  static Future<int?> handle() => _call('getHandle');

  static Future<T?> _call<T>(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on MissingPluginException {
      return null; // No window (tests).
    }
  }
}
