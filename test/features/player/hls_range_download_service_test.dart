import 'package:asmr_client/features/player/audio_playback_service.dart';
import 'package:asmr_client/features/player/hls_range_download_service.dart';
import 'package:asmr_client/app/developer_log.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Eara chapter becomes an HLS download with its exact time range', () {
    final spec = HlsRangeDownloadSpec.fromQueueItem(
      AudioQueueItem(
        uri: Uri.parse(
          'https://v.weeab0o.xyz/RJ01778894.m3u8'
          '#eara-chapter=190000,1355000&file=02.m4a',
        ),
        headers: const {'Referer': 'https://japaneseasmr.com/'},
        id: 'eara:153256:chapter-2',
        title: '02.m4a',
        album: 'Eara work',
      ),
    );

    expect(spec.uri.toString(), 'https://v.weeab0o.xyz/RJ01778894.m3u8');
    expect(spec.cacheNamespace, 'eara:153256:chapter-2');
    expect(spec.startMs, 190000);
    expect(spec.endMs, 1355000);
    expect(spec.headers, {'Referer': 'https://japaneseasmr.com/'});
    expect(spec.downloadId, hasLength(64));
    expect(spec.toChannelArguments()['uri'], spec.uri.toString());
  });

  test('ordinary HLS download covers the whole item', () {
    final spec = HlsRangeDownloadSpec.fromQueueItem(
      AudioQueueItem(
        uri: Uri.parse('https://media.example/track.m3u8'),
        headers: const {},
        id: 'asmr.one:123:track-1',
        title: 'Track',
        album: 'Work',
      ),
    );

    expect(spec.startMs, 0);
    expect(spec.endMs, isNull);
    expect(spec.allowInteractiveVerification, isFalse);
  });

  test('Japanese ASMR HLS download opts into interactive verification', () {
    final spec = HlsRangeDownloadSpec.fromQueueItem(
      AudioQueueItem(
        uri: Uri.parse('https://v.weeab0o.xyz/track.m3u8'),
        headers: const {'Referer': 'https://japaneseasmr.com/'},
        id: 'japanese-asmr:153431:audio',
        title: 'Track',
        album: 'Work',
      ),
    );

    expect(spec.allowInteractiveVerification, isTrue);
    expect(spec.toChannelArguments()['allowInteractiveVerification'], isTrue);
  });

  test('non-HLS sources cannot be submitted to the HLS downloader', () {
    expect(
      () => HlsRangeDownloadSpec.fromQueueItem(
        AudioQueueItem(
          uri: Uri.parse('https://media.example/track.m4a'),
          headers: const {},
          id: 'work:track',
          title: 'Track',
          album: 'Work',
        ),
      ),
      throwsArgumentError,
    );
  });

  test('treats malformed native HLS event fields defensively', () {
    final event = HlsRangeDownloadEvent.fromMap({
      'id': 12,
      'state': 99,
      'error': 13,
    });

    expect(event.downloadId, '12');
    expect(event.state, HlsRangeDownloadState.failed);
    expect(event.error, '13');
  });

  test('download service passes the same namespace used by playback', () async {
    const channel = MethodChannel('test/hls_download');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    MethodCall? receivedCall;
    messenger.setMockMethodCallHandler(channel, (call) async {
      receivedCall = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    const service = HlsRangeDownloadService(
      methodChannel: channel,
      eventChannel: EventChannel('test/hls_download_events'),
    );
    final item = AudioQueueItem(
      uri: Uri.parse(
        'https://v.weeab0o.xyz/RJ01778894.m3u8'
        '#eara-chapter=190000,1355000&file=02.m4a',
      ),
      headers: const {'Referer': 'https://japaneseasmr.com/'},
      id: 'eara:153256:chapter-2',
      title: '02.m4a',
      album: 'Eara work',
    );

    final id = await service.download(item);

    expect(receivedCall?.method, 'startRangeDownload');
    expect(receivedCall?.arguments['cacheNamespace'], item.id);
    expect(receivedCall?.arguments['startMs'], 190000);
    expect(receivedCall?.arguments['endMs'], 1355000);
    expect(id, receivedCall?.arguments['downloadId']);
  });

  test('records HLS cache lifecycle operations', () async {
    const channel = MethodChannel('test/hls_download_logs');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cacheSpace') return 1234;
      if (call.method == 'cancelRangeDownload') return true;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final logs = DeveloperLogService();
    final service = HlsRangeDownloadService(
      methodChannel: channel,
      eventChannel: const EventChannel('test/hls_download_events_logs'),
      developerLogs: logs,
    );
    final item = AudioQueueItem(
      uri: Uri.parse('https://media.example/track.m3u8'),
      headers: const {},
      id: 'asmr-one:123:track-1',
      title: 'Track',
      album: 'Work',
    );

    await service.download(item);
    await service.cancel(item);
    await service.remove(item);
    await service.cacheSpace();

    final messages = logs.entries.map((entry) => entry.message);
    expect(
      messages.any((message) => message.startsWith('HLS 区间下载已开始')),
      isTrue,
    );
    expect(
      messages.any((message) => message.startsWith('HLS 区间下载已取消')),
      isTrue,
    );
    expect(
      messages.any((message) => message.startsWith('HLS 区间缓存已清理')),
      isTrue,
    );
    expect(
      messages.any((message) => message.startsWith('HLS 缓存空间读取完成')),
      isTrue,
    );
  });
}
