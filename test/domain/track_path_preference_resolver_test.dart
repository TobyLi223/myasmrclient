import 'package:asmr_client/domain/track_node.dart';
import 'package:asmr_client/domain/track_path_preference_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

TrackNode _folder(String key, String title, {String? parent, int order = 0}) =>
    TrackNode(
      trackKey: key,
      parentKey: parent,
      title: title,
      type: 'folder',
      sortOrder: order,
    );

TrackNode _audio(String key, String title, {String? parent, int order = 0}) =>
    TrackNode(
      trackKey: key,
      parentKey: parent,
      title: title,
      type: 'audio',
      streamUrl: 'https://media.example/$title',
      sortOrder: order,
    );

void main() {
  test('prefers a folder containing the selected audio type', () {
    final tracks = [
      _folder('mp3', 'MP3'),
      _audio('mp3-track', 'voice.mp3', parent: 'mp3'),
      _folder('flac', 'FLAC', order: 1),
      _audio('flac-track', 'voice.flac', parent: 'flac'),
    ];

    expect(
      TrackPathPreferenceResolver.expansionPath(
        tracks,
        preferredAudioType: 'flac',
      ),
      ['flac'],
    );
  });

  test('prefers the effects folder before the selected encoding', () {
    final tracks = [
      _folder('main', '本編'),
      _audio('main-track', 'voice.flac', parent: 'main'),
      _folder('effects', '効果音', order: 1),
      _audio('effects-track', 'sound.mp3', parent: 'effects'),
    ];

    expect(
      TrackPathPreferenceResolver.expansionPath(
        tracks,
        preferEffectsFolder: true,
        preferredAudioType: 'flac',
      ),
      ['effects'],
    );
  });

  test('recognizes an SFX marker in folder names', () {
    final tracks = [
      _folder('voice', 'Voice'),
      _audio('voice-track', 'voice.flac', parent: 'voice'),
      _folder('sfx', 'SFX', order: 1),
      _audio('sfx-track', 'ambience.wav', parent: 'sfx'),
    ];

    expect(
      TrackPathPreferenceResolver.expansionPath(
        tracks,
        preferEffectsFolder: true,
      ),
      ['sfx'],
    );
  });

  test('returns all ancestors needed to open a nested preferred folder', () {
    final tracks = [
      _folder('root', '音声'),
      _folder('voice', 'ボイス', parent: 'root'),
      _audio('track', '001.mp3', parent: 'voice'),
    ];

    expect(
      TrackPathPreferenceResolver.expansionPath(
        tracks,
        preferredAudioType: 'mp3',
      ),
      ['root', 'voice'],
    );
  });

  test('uses media type when the selected audio filename has no extension', () {
    final tracks = [
      _folder('wave', 'Wave'),
      TrackNode(
        trackKey: 'track',
        parentKey: 'wave',
        title: 'Audio',
        type: 'audio',
        mimeType: 'audio/wav',
        sortOrder: 0,
      ),
    ];

    expect(
      TrackPathPreferenceResolver.expansionPath(
        tracks,
        preferredAudioType: 'wav',
      ),
      ['wave'],
    );
  });

  test('returns an empty path when there are no expandable audio folders', () {
    expect(
      TrackPathPreferenceResolver.expansionPath([
        _audio('root-track', 'voice.mp3'),
        _folder('empty', 'Empty'),
      ]),
      isEmpty,
    );
  });
}
