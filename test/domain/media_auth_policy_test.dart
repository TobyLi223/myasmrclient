import 'package:asmr_client/domain/media_auth_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only sends an asmr-one token to the API origin', () {
    expect(
      maySendAsmrOneToken(
        sourceKey: 'asmr-one',
        uri: Uri.parse('https://api.asmr.one/api/user'),
      ),
      isTrue,
    );
    expect(
      maySendAsmrOneToken(
        sourceKey: 'asmr-one',
        uri: Uri.parse('https://cdn.example/audio.mp3'),
      ),
      isFalse,
    );
    expect(
      maySendAsmrOneToken(
        sourceKey: 'asmr-one',
        uri: Uri.parse('https://api.asmr.one.evil.test/audio.mp3'),
      ),
      isFalse,
    );
    expect(
      maySendAsmrOneToken(
        sourceKey: 'eara',
        uri: Uri.parse('https://api.asmr.one/api/user'),
      ),
      isFalse,
    );
    expect(
      maySendAsmrOneToken(
        sourceKey: 'asmr-one',
        uri: Uri.parse('https://api.asmr-100.com/api/media/stream/hash'),
      ),
      isTrue,
    );
    expect(
      maySendAsmrOneToken(
        sourceKey: 'asmr-one',
        uri: Uri.parse('http://api.asmr.one/api/media/stream/hash'),
      ),
      isFalse,
    );
  });
}
