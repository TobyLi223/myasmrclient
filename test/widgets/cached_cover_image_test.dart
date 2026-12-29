import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:asmr_client/data/local/disk_image_cache.dart';
import 'package:asmr_client/widgets/cached_cover_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('player-cover-test');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  testWidgets('cover placeholder uses the caller ratio and bundled artwork', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: CachedCoverImage(url: null, fallbackAspectRatio: 1.3),
          ),
        ),
      ),
    );

    await tester.pump();

    final ratio = tester.widget<AspectRatio>(find.byType(AspectRatio));
    expect(ratio.aspectRatio, 1.3);
    expect(
      find.image(const AssetImage('assets/cover_placeholder_thumb.jpg')),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(AspectRatio)).width, 200);
    expect(
      tester.getSize(find.byType(AspectRatio)).height,
      closeTo(200 / 1.3, 0.01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads authenticated artwork instead of staying on placeholder', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    final artworkUri = Uri.parse('https://api.asmr.one/api/cover/work.jpg');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CachedCoverImage(
            url: artworkUri.toString(),
            sourceKey: 'asmr-one',
            cache: cache,
            headersLoader: (sourceKey, uri) async => {
              'authorization': 'Bearer $sourceKey cover-token',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(cache.requestUri, artworkUri);
    expect(
      cache.requestHeaders?['authorization'],
      'Bearer asmr-one cover-token',
    );
    expect(find.byType(Image), findsNWidgets(2));
  });

  testWidgets('renders a persisted thumbnail without reading the file cache', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    final bytes = (await tester.runAsync(imageFile.readAsBytes))!;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CachedCoverImage(
            url: 'https://api.asmr.one/api/cover/work-240x240.jpg',
            cachedBytes: bytes,
            cache: cache,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(cache.requestUri, isNull);
    expect(find.byType(Image), findsNWidgets(2));
  });

  testWidgets('reuses a loaded cover file after its card is remounted', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    const artworkUrl = 'https://ja.example/cover/remounted.jpg';

    Future<void> showCover() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: artworkUrl,
              sourceKey: 'japanese-asmr',
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showCover();
    expect(cache.requestCount, 1);
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await showCover();

    expect(cache.requestCount, 1);
  });

  testWidgets('reuses a cover across sources when request headers match', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    const artworkUrl = 'https://pic.weeabo0.xyz/RJ000123_img_main.jpg';

    Future<void> showCover(String sourceKey) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: artworkUrl,
              sourceKey: sourceKey,
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showCover('japanese-asmr');
    expect(cache.requestCount, 1);

    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CachedCoverImage(
            url: artworkUrl,
            sourceKey: 'eara',
            cache: cache,
          ),
        ),
      ),
    );
    expect(
      tester.widgetList<Image>(find.byType(Image)).any(_usesFileProvider),
      isTrue,
      reason: 'a warmed cover must remain visible on the first frame',
    );
    await tester.pumpAndSettle();

    expect(find.byType(Image), findsNWidgets(2));
    expect(
      tester.widgetList<Image>(find.byType(Image)).any(_usesFileProvider),
      isTrue,
    );
    expect(cache.requestCount, 1);
  });

  testWidgets('does not keep the previous cover while a new URL loads', (
    tester,
  ) async {
    final firstFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final secondFile = File(
      '${directory.path}${Platform.pathSeparator}next-cover.jpg',
    );
    final firstBytes = await tester.runAsync(firstFile.readAsBytes);
    await tester.runAsync(() => secondFile.writeAsBytes(firstBytes!));
    final nextFile = Completer<File>();
    final cache = _SequencedDiskImageCache(
      firstFile: firstFile,
      secondFile: nextFile.future,
    );

    Future<void> showCover(String url) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              key: const ValueKey('reused-cover'),
              url: url,
              sourceKey: 'asmr-one',
              cache: cache,
              headersLoader: (_, _) async => const {'authorization': 'token'},
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }

    await showCover('https://api.asmr.one/api/cover/first.jpg');
    expect(_fileImagePaths(tester), [firstFile.path]);

    await showCover('https://api.asmr.one/api/cover/second.jpg');
    expect(
      _fileImagePaths(tester),
      isEmpty,
      reason: 'the first work cover must not be shown for the next URL',
    );

    nextFile.complete(secondFile);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    expect(_fileImagePaths(tester), [secondFile.path]);
  });

  testWidgets(
    'keeps the decoded cover while the same URL receives hydrated bytes',
    (tester) async {
      final imageFile = File(
        '${Directory.current.path}${Platform.pathSeparator}'
        'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
      );
      final cache = _RecordingDiskImageCache(directory, imageFile);
      final initialBytes = await tester.runAsync(imageFile.readAsBytes);
      final hydratedBytes = Uint8List.fromList(initialBytes!);
      const artworkUrl = 'https://api.asmr.one/api/cover/hydrated.jpg';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: artworkUrl,
              sourceKey: 'asmr-one',
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_fileImagePaths(tester), [imageFile.path]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: artworkUrl,
              sourceKey: 'asmr-one',
              cachedBytes: hydratedBytes,
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(_fileImagePaths(tester), [
        imageFile.path,
      ], reason: 'cache hydration must not flash back to the placeholder');
    },
  );

  testWidgets(
    'keeps the decoded cover while hydration switches to a thumbnail URL',
    (tester) async {
      final imageFile = File(
        '${Directory.current.path}${Platform.pathSeparator}'
        'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
      );
      final cache = _RecordingDiskImageCache(directory, imageFile);
      final hydratedBytes = await tester.runAsync(imageFile.readAsBytes);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: 'https://api.asmr.one/api/cover/full.jpg',
              sourceKey: 'asmr-one',
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(_fileImagePaths(tester), [imageFile.path]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: 'https://api.asmr.one/api/cover/thumb.jpg',
              sourceKey: 'asmr-one',
              cachedBytes: Uint8List.fromList(hydratedBytes!),
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        _fileImagePaths(tester),
        [imageFile.path],
        reason:
            'a hydrated thumbnail URL must replace the frame without a '
            'placeholder flash',
      );
    },
  );

  testWidgets('ignores a stale cover request that finishes after the new URL', (
    tester,
  ) async {
    final firstFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final secondFile = File(
      '${directory.path}${Platform.pathSeparator}next-cover-race.jpg',
    );
    final firstResult = Completer<File>();
    final secondResult = Completer<File>();
    final cache = _RaceDiskImageCache(
      firstResult: firstResult.future,
      secondResult: secondResult.future,
    );

    Future<void> showCover(String url) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              key: const ValueKey('race-cover'),
              url: url,
              sourceKey: 'asmr-one',
              cache: cache,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await showCover('https://api.asmr.one/api/cover/first-race.jpg');
    await showCover('https://api.asmr.one/api/cover/second-race.jpg');

    secondResult.complete(secondFile);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    expect(_fileImagePaths(tester), [secondFile.path]);

    firstResult.complete(firstFile);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    expect(_fileImagePaths(tester), [
      secondFile.path,
    ], reason: 'a late old request must not replace the current cover');
  });

  testWidgets('does not reuse a cover after loader headers change', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    var token = 'first-session';
    const artworkUrl = 'https://api.asmr.one/api/cover/remounted.jpg';

    Future<void> showCover() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CachedCoverImage(
              url: artworkUrl,
              sourceKey: 'asmr-one',
              cache: cache,
              headersLoader: (_, _) async => {'authorization': token},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await showCover();
    token = 'second-session';
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await showCover();

    expect(cache.requestCount, 2);
    expect(cache.requestHeaders?['authorization'], 'second-session');
  });

  testWidgets('falls back to the disk cache when persisted bytes are corrupt', (
    tester,
  ) async {
    final imageFile = File(
      '${Directory.current.path}${Platform.pathSeparator}'
      'assets${Platform.pathSeparator}cover_placeholder_thumb.jpg',
    );
    final cache = _RecordingDiskImageCache(directory, imageFile);
    final artworkUri = Uri.parse('https://api.asmr.one/api/cover/work.jpg');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CachedCoverImage(
            url: artworkUri.toString(),
            cachedBytes: Uint8List.fromList([1, 2, 3]),
            cache: cache,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(cache.requestUri, artworkUri);
    final images = tester.widgetList<Image>(find.byType(Image));
    expect(images.any(_usesFileProvider), isTrue);
    expect(images.any((image) => image.image is MemoryImage), isFalse);
  });
}

bool _usesFileProvider(Image image) {
  ImageProvider<Object> provider = image.image;
  while (provider is ResizeImage) {
    provider = provider.imageProvider;
  }
  return provider is FileImage;
}

List<String> _fileImagePaths(WidgetTester tester) => [
  for (final image in tester.widgetList<Image>(find.byType(Image)))
    if (_fileFor(image) case final file?) file.path,
];

File? _fileFor(Image image) {
  ImageProvider<Object> provider = image.image;
  while (provider is ResizeImage) {
    provider = provider.imageProvider;
  }
  return provider is FileImage ? provider.file : null;
}

class _RecordingDiskImageCache extends DiskImageCache {
  _RecordingDiskImageCache(Directory directory, this.imageFile)
    : super(directory: directory);

  final File imageFile;
  Uri? requestUri;
  Map<String, String>? requestHeaders;
  var requestCount = 0;

  @override
  Future<File> getFile(
    Uri uri, {
    String? sourceKey,
    Map<String, String> headers = const {},
  }) async {
    requestCount++;
    requestUri = uri;
    requestHeaders = headers;
    return imageFile;
  }
}

class _SequencedDiskImageCache extends DiskImageCache {
  _SequencedDiskImageCache({required this.firstFile, required this.secondFile})
    : super(directory: firstFile.parent);

  final File firstFile;
  final Future<File> secondFile;
  var requestCount = 0;

  @override
  Future<File> getFile(
    Uri uri, {
    String? sourceKey,
    Map<String, String> headers = const {},
  }) {
    requestCount++;
    return requestCount == 1 ? Future.value(firstFile) : secondFile;
  }
}

class _RaceDiskImageCache extends DiskImageCache {
  _RaceDiskImageCache({required this.firstResult, required this.secondResult})
    : super(directory: Directory.systemTemp);

  final Future<File> firstResult;
  final Future<File> secondResult;
  var requestCount = 0;

  @override
  Future<File> getFile(
    Uri uri, {
    String? sourceKey,
    Map<String, String> headers = const {},
  }) {
    requestCount++;
    return requestCount == 1 ? firstResult : secondResult;
  }
}
