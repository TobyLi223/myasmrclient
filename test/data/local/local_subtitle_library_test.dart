import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:asmr_client/data/local/local_subtitle_library.dart';

void main() {
  late Directory directory;
  late LocalSubtitleLibrary library;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('subtitle-library-test');
    library = LocalSubtitleLibrary(storageDirectory: directory);
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test(
    'imports subtitle files from a ZIP and ignores unrelated documents',
    () async {
      final imported = await library.importZip(
        base64Decode(_zipFixture),
        archiveName: 'captions.zip',
      );

      expect(imported, 2);
      expect(library.subtitleCount, 2);
      expect(library.workRjs, {'RJ123456'});
      expect(
        library.textForTrack(rj: 'RJ123456', trackPath: 'audio/01 ささやき.mp3'),
        contains('静かな夜です'),
      );
    },
  );

  test('searches subtitle bodies by contained text', () async {
    await library.importZip(
      base64Decode(_zipFixture),
      archiveName: 'captions.zip',
    );

    final results = library.searchBody('おやすみ');

    expect(results, hasLength(1));
    expect(results.single.rj, 'RJ123456');
    expect(results.single.text, contains('おやすみなさい'));
  });

  test(
    'reloads an imported index and matches RJ independently of source',
    () async {
      await library.importZip(
        base64Decode(_zipFixture),
        archiveName: 'captions.zip',
      );
      final reloaded = LocalSubtitleLibrary(storageDirectory: directory);
      await reloaded.load();

      expect(
        reloaded.textForTrack(
          rj: 'rj123456',
          trackPath: 'another-source/scene-2.mp3',
        ),
        contains('おやすみなさい'),
      );
    },
  );

  test('archive filename can supply an RJ when member paths omit it', () async {
    final imported = await library.importZip(
      base64Decode(_singleSubtitleZip),
      archiveName: 'RJ765432-extra-subtitles.zip',
    );

    expect(imported, 1);
    expect(library.workRjs, {'RJ765432'});
  });

  test(
    'retries loading the same instance after an invalid JSON index',
    () async {
      final index = File(
        '${directory.path}${Platform.pathSeparator}subtitles.json',
      );
      await index.writeAsString('{');

      await expectLater(library.load(), throwsFormatException);

      await index.writeAsString(
        jsonEncode([
          {
            'rj': 'RJ123456',
            'path': 'RJ123456/dialogue.lrc',
            'text': 'Recovered',
          },
        ]),
      );
      await library.load();

      expect(library.subtitleCount, 1);
      expect(
        library.textForTrack(rj: 'RJ123456', trackPath: 'dialogue.mp3'),
        'Recovered',
      );
    },
  );

  test(
    'duplicate RJ and path replaces the entry and counts the accepted member',
    () async {
      Future<Uint8List> zipWithText(String text) async {
        final archive = Archive()
          ..addFile(ArchiveFile.string('RJ123456/dialogue.lrc', text));
        return Uint8List.fromList(ZipEncoder().encode(archive));
      }

      expect(await library.importZip(await zipWithText('Old transcript')), 1);
      expect(await library.importZip(await zipWithText('New transcript')), 1);

      expect(library.subtitleCount, 1);
      expect(library.searchBody('Old transcript'), isEmpty);
      expect(
        library.searchBody('New transcript').single.text,
        'New transcript',
      );
    },
  );
}

const _zipFixture =
    'UEsDBBQAAAgIAPlrkl2O1y5HPgAAADcAAAAcAAAAUkoxMjM0NTYvMDEg44GV44GV44KE44GNLmxyY4o2MLAyMNAzMIh93Dj5cdPkx42rHzcufNy4npcrGiRlCpJ6OXfm48bux42rni6Z87hx+ePGmQAAAAD//wMAUEsDBBQAAAAIAPlrkl0IKPLFOAAAADkAAAAUAAAAUkoxMjM0NTYvc2NlbmUtMi5zcnQy5OUyMLACIx0DAwMFXV07BaiAEUiAl+txY9fjppbHjTMfN+5/3LjqcePUx40tvFwAAAAA//8DAFBLAwQUAAAACAD5a5JdcOgXSBgAAAAQAAAACQAAAFJFQURNRS5tZMpMz8svSlUoycgsVkjLzEkFAAAA//8DAFBLAQIUABQAAAgIAPlrkl2O1y5HPgAAADcAAAAcAAAAAAAAAAAAAAAAAAAAAABSSjEyMzQ1Ni8wMSDjgZXjgZXjgoTjgY0ubHJjUEsBAhQAFAAAAAgA+WuSXQgo8sU4AAAAOQAAABQAAAAAAAAAAAAAAAAAeAAAAFJKMTIzNDU2L3NjZW5lLTIuc3J0UEsBAhQAFAAAAAgA+WuSXXDoF0gYAAAAEAAAAAkAAAAAAAAAAAAAAAAA4gAAAFJFQURNRS5tZFBLBQYAAAAAAwADAMMAAAAhAQAAAAA=';

const _singleSubtitleZip =
    'UEsDBBQAAAAIABZrkl2GphA2DQAAAAUAAAAVAAAAY2FwdGlvbnMvZGlhbG9ndWUudHh0ykjNyckHAAAA//8DAFBLAQIUABQAAAAIABZrkl2GphA2DQAAAAUAAAAVAAAAAAAAAAAAAAAAAAAAAABjYXB0aW9ucy9kaWFsb2d1ZS50eHRQSwUGAAAAAAEAAQBDAAAAQAAAAAAA';
