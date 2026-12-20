import 'package:flutter/services.dart';

/// Keeps the foreground Android activity awake only while playback is active
/// and the user has enabled the matching preference.
class ScreenAwakeCoordinator {
  ScreenAwakeCoordinator._();

  static final instance = ScreenAwakeCoordinator._();
  static const _channel = MethodChannel(
    'com.asmrclient.asmr_client/screen_awake',
  );

  bool _keepScreenOnWhilePlaying = false;
  bool _isPlaying = false;

  Future<void> setKeepScreenOnWhilePlaying(bool value) async {
    _keepScreenOnWhilePlaying = value;
    await _sync();
  }

  Future<void> setPlaybackActive(bool value) async {
    _isPlaying = value;
    await _sync();
  }

  Future<void> _sync() async {
    try {
      await _channel.invokeMethod<void>(
        'setKeepScreenOn',
        _keepScreenOnWhilePlaying && _isPlaying,
      );
    } on MissingPluginException {
      // Other platforms simply keep their native default behavior.
    } on PlatformException {
      // A screen-awake failure must not interrupt audio playback.
    }
  }
}
