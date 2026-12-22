import 'package:flutter/services.dart';

/// Makes the app window cover the whole monitor, without its title bar (windows/runner/flutter_window.cpp).
abstract final class WindowFullScreen {
  static const _channel = MethodChannel('tufapp/window');

  static Future<void> set(bool on) async {
    try {
      await _channel.invokeMethod<void>('setFullScreen', on);
    } on MissingPluginException {
      // No window (tests).
    }
  }
}
