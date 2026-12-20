import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formats HTTP authorization failures for the playback UI', () {
    expect(readablePlaybackError('Response code: 403'), contains('403'));
  });

  test('formats timeouts without exposing signed request URLs', () {
    final message = readablePlaybackError(
      'timeout https://cdn.example/audio.mp3?token=private&sig=secret',
    );

    expect(message, contains('超时'));
    expect(message, isNot(contains('private')));
    expect(message, isNot(contains('secret')));
    expect(message, isNot(contains('/audio.mp3')));
  });

  test('redacts full authorization header values', () {
    final message = readablePlaybackError(
      'request failed Authorization: Bearer private-token',
    );

    expect(message, isNot(contains('private-token')));
    expect(message, contains('[凭据已隐藏]'));
  });
}
