import 'dart:convert';
import 'dart:io';

import 'package:asmr_client/domain/card_tag_category.dart';
import 'package:asmr_client/domain/eara_chapter_reference.dart';
import 'package:asmr_client/domain/work_card_metadata.dart';
import 'package:asmr_client/data/remote/eara_repository.dart';
import 'package:asmr_client/data/remote/eara_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  group('EaraRepository', () {
    test(
      'uses the verified Eara base and rejects JapaneseASMR configuration',
      () {
        expect(
          EaraRepository.backendBaseUriFromEnvironmentValue(''),
          Uri.parse('https://earaasmr.com'),
        );
        expect(
          () => EaraRepository.backendBaseUriFromEnvironmentValue(
            'https://japaneseasmr.com',
          ),
          throwsArgumentError,
        );
      },
    );

    test('parses Eara jp-asmr workId and mainCoverUrl fields', () {
      final parser = const EaraParser();
      final results = parser.parseSearch('''
        {
          "items": [{
            "tagDetails": [],
            "workId": 150207,
            "rj": "RJ01700554",
            "title": "Sample Japanese ASMR work",
            "circle": "Sample Circle",
            "cvs": ["Sample CV"],
            "tags": ["ASMR"],
            "releaseDate": "2026-08-29",
            "publishedAt": "2026-09-04T08:00:00+08:00",
            "mainCoverUrl": "https://pic.weeabo0.xyz/sample.jpg",
            "pageUrl": "https://japaneseasmr.com/150207/",
            "allAges": false,
            "source": "jp-asmr"
          }],
          "total": 1,
          "limit": 20,
          "offset": 0,
          "sort": "release",
          "serverTimeEpochMs": 0
        }
      ''');

      expect(results.items, hasLength(1));
      expect(results.items.single.sourceId, '150207');
      expect(results.items.single.rj, 'RJ01700554');
      expect(
        results.items.single.coverUrl,
        'https://pic.weeabo0.xyz/sample.jpg',
      );
      expect(results.items.single.pageUrl, 'https://japaneseasmr.com/150207/');
    });

    test('preserves edition identities for card switching metadata', () {
      final work = const EaraParser()
          .parseSearch('''
            {
              "items": [{
                "id": 1717220,
                "rj": "RJ01717220",
                "title": "Translated Eara work",
                "translation_info": {"is_original": false, "lang": "zh-CN"},
                "other_language_editions_in_db": [
                  {
                    "id": 1717221,
                    "source_id": "RJ01717221",
                    "lang": "JPN",
                    "title": "Original Eara title"
                  }
                ]
              }]
            }
          ''')
          .items
          .single;

      final metadata = WorkCardMetadata.fromSourceWork(work);

      expect(metadata.currentLanguage, 'zh-CN');
      expect(metadata.relatedEditions, hasLength(1));
      expect(metadata.relatedEditions.single.sourceId, '1717221');
      expect(metadata.relatedEditions.single.workNo, 'RJ01717221');
    });

    test('resolves relative covers against Eara, not the page URL', () {
      final results = const EaraParser().parseSearch('''
            {
              "items": [{
                "workId": 153256,
                "rj": "RJ01778894",
                "title": "Sample",
                "pageUrl": "https://japaneseasmr.com/153256/",
                "mainCoverUrl": "/RJ01778894_img_main.jpg"
              }, {
                "workId": 153257,
                "rj": "RJ01778895",
                "title": "Bad media host",
                "mainCoverUrl": "https://japaneseasmr.com/cover.jpg"
              }]
            }
            ''', relativeBaseUri: Uri.parse('https://earaasmr.com')).items;

      expect(
        results.first.coverUrl,
        'https://earaasmr.com/RJ01778894_img_main.jpg',
      );
      expect(results.first.pageUrl, 'https://japaneseasmr.com/153256/');
      expect(results.last.coverUrl, isNull);
    });

    test(
      'parses relative covers, tag objects, and millisecond work duration',
      () {
        final results = const EaraParser().parseSearch('''
        {
          "items": [{
            "id": "work-9",
            "rj": "RJ00999999",
            "title": "Night Rain",
            "page_url": "https://japaneseasmr.com/work/RJ00999999",
            "coverImage": {"url": "/images/night-rain.jpg"},
            "tags": [{"name": "Whispers"}, {"tag": "Sleep"}, "Binaural"],
            "duration_ms": "90500"
          }]
        }
      ''');

        expect(
          results.items.single.coverUrl,
          'https://earaasmr.com/images/night-rain.jpg',
        );
        expect(results.items.single.tags, ['Whispers', 'Sleep', 'Binaural']);
        expect(
          results.items.single.duration,
          const Duration(milliseconds: 90500),
        );
      },
    );

    test('keeps Japanese source classifications separate from work tags', () {
      final result = const EaraParser()
          .parseSearch('''
        {
          "items": [{
            "id": 12,
            "rj": "RJ00000012",
            "title": "Evening Rain",
            "rating": "NSFW",
            "request": "Requested",
            "tags": ["Whispers"]
          }]
        }
      ''')
          .items
          .single;

      expect(result.tags, ['Whispers']);
      expect(
        WorkCardMetadata.fromSourceWork(result)
            .valueFor(CardTagCategory.classification),
        'NSFW · Requested',
      );
    });

    test('parses delimited tags and numeric-string seconds', () {
      final results = const EaraParser().parseSearch('''
        {
          "items": [{
            "id": "work-11",
            "rj": "RJ00000011",
            "title": "Evening Rain",
            "page_url": "/work/RJ00000011",
            "thumbnail_url": "/covers/evening-rain.jpg",
            "tags": "ASMR, Relaxation; Sleep",
            "duration_seconds": "90.25"
          }]
        }
      ''');

      expect(
        results.items.single.coverUrl,
        'https://earaasmr.com/covers/evening-rain.jpg',
      );
      expect(results.items.single.tags, ['ASMR', 'Relaxation', 'Sleep']);
      expect(
        results.items.single.duration,
        const Duration(milliseconds: 90250),
      );
    });

    test('does not turn missing or zero Eara duration into a visible zero', () {
      const parser = EaraParser();
      final results = parser.parseSearch('''
        {
          "items": [
            {"id": 1, "rj": "RJ00000001", "title": "Zero", "duration": 0},
            {"id": 2, "rj": "RJ00000002", "title": "Missing"},
            {"id": 3, "rj": "RJ00000003", "title": "Millis", "duration": {"value": 2500, "unit": "ms"}},
            {"id": 4, "rj": "RJ00000004", "title": "Minutes", "duration": {"value": 3, "unit": "minutes"}}
          ]
        }
      ''');

      expect(results.items[0].duration, isNull);
      expect(results.items[1].duration, isNull);
      expect(results.items[2].duration, const Duration(milliseconds: 2500));
      expect(results.items[3].duration, const Duration(minutes: 3));
    });

    test('uses memo totalDuration when Eara duration is empty', () {
      final results = const EaraParser().parseSearch('''
        {"items":[
          {"id":1,"rj":"RJ00000001","title":"Memo duration","duration":0,"memo":{"totalDuration":3210}}
        ]}
      ''');

      expect(results.items.single.duration, const Duration(seconds: 3210));
    });

    test('preserves MIME aliases and media URL aliases', () async {
      final parser = const EaraParser();
      final nodes = parser.parseTracks('''[
        {"id":"v","type":"file","mime_type":"video/mp4","media_stream_url":"https://media.test/a"},
        {"id":"i","type":"file","mimeType":"image/webp","mediaUrl":"https://media.test/b"}
      ]''');
      expect(nodes[0].mimeType, 'video/mp4');
      expect(nodes[0].streamUrl, 'https://media.test/a');
      expect(nodes[1].mimeType, 'image/webp');
      expect(nodes[1].streamUrl, isNull);
      expect(nodes[1].downloadUrl, 'https://media.test/b');
    });

    test('keeps Eara playback and download URL candidates separate', () {
      final nodes = const EaraParser().parseTracks('''
        [
          {
            "id":"both",
            "streamUrl":"https://media.test/stream.mp3",
            "mediaUrl":"https://media.test/download.mp3"
          },
          {
            "id":"blank-aliases",
            "streamUrl":"",
            "stream_url":"https://media.test/fallback-stream.mp3",
            "mediaDownloadUrl":"",
            "media_download_url":"https://media.test/fallback-download.mp3"
          },
          {"id":"url-alias","url":"https://media.test/url-download.mp3"}
        ]
      ''');

      expect(nodes[0].streamUrl, 'https://media.test/stream.mp3');
      expect(nodes[0].downloadUrl, 'https://media.test/download.mp3');
      expect(nodes[1].streamUrl, 'https://media.test/fallback-stream.mp3');
      expect(nodes[1].downloadUrl, 'https://media.test/fallback-download.mp3');
      expect(nodes[2].streamUrl, isNull);
      expect(nodes[2].downloadUrl, 'https://media.test/url-download.mp3');
    });

    test('parses live trackTree envelope', () {
      final nodes = const EaraParser().parseTracks('''
        {"trackTree":[{"id":"folder","type":"folder","title":"Main","children":[{"id":"voice","type":"file","title":"Voice.mp3","duration":12.5,"mediaStreamUrl":"https://media.test/voice.mp3"}]}]}
      ''');
      expect(nodes.map((node) => node.trackKey), ['folder', 'voice']);
      expect(nodes.last.parentKey, 'folder');
      expect(nodes.last.duration, const Duration(milliseconds: 12500));
      expect(nodes.last.streamUrl, 'https://media.test/voice.mp3');
    });

    test('keeps repeated directory-local track ids globally unique', () {
      final nodes = const EaraParser().parseTracks('''
        [
          {
            "id":"folder-a",
            "type":"folder",
            "title":"Folder A",
            "children":[{"id":"voice","type":"folder","title":"Voice","children":[{"id":"part","type":"audio","title":"Part"}]}]
          },
          {
            "id":"folder-b",
            "type":"folder",
            "title":"Folder B",
            "children":[{"id":"voice","type":"folder","title":"Voice","children":[{"id":"part","type":"audio","title":"Part"}]}]
          }
        ]
      ''');

      expect(
        nodes.map((node) => node.trackKey).toSet(),
        hasLength(nodes.length),
      );
      final voiceFolders = nodes
          .where((node) => node.title == 'Voice')
          .toList();
      expect(voiceFolders, hasLength(2));
      final firstVoice = voiceFolders[0];
      final secondVoice = voiceFolders[1];
      expect(firstVoice.trackKey, isNot(secondVoice.trackKey));
      expect(
        nodes.where((node) => node.parentKey == firstVoice.trackKey),
        hasLength(1),
      );
      expect(
        nodes.where((node) => node.parentKey == secondVoice.trackKey),
        hasLength(1),
      );
    });

    test('resolves the final Eara HLS chapter end from its VOD playlist', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/api/jp-asmr/tracks') {
          return http.Response('''
            {"trackTree":[
              {"id":"first","title":"First.m4a","type":"audio","duration":10,
                "streamUrl":"https://v.weeab0o.xyz/RJ01734892.m3u8#eara-chapter=0,10000&file=First.m4a"},
              {"id":"last","title":"Last.m4a","type":"audio",
                "streamUrl":"https://v.weeab0o.xyz/RJ01734892.m3u8#eara-chapter=10000,&file=Last.m4a"}
            ]}
          ''', 200);
        }
        if (request.url.host == 'v.weeab0o.xyz' &&
            request.url.path == '/RJ01734892.m3u8') {
          expect(request.headers['referer'], 'https://japaneseasmr.com/');
          return http.Response(
            '#EXTM3U\n'
            '#EXT-X-PLAYLIST-TYPE:VOD\n'
            '#EXTINF:10.0,\nseg0.ts\n'
            '#EXTINF:8.5,\nseg1.ts\n'
            '#EXT-X-ENDLIST\n',
            200,
            headers: {'content-type': 'application/vnd.apple.mpegurl'},
          );
        }
        fail(
          'Unexpected Eara media request: ${request.url.host}${request.url.path}',
        );
      });
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://earaasmr.com'),
        client: client,
      );

      final tracks = await repository.getTracks('RJ01734892');
      final firstChapter = EaraChapterReference.parse(
        Uri.parse(tracks.first.streamUrl!),
      );
      final lastChapter = EaraChapterReference.parse(
        Uri.parse(tracks.last.streamUrl!),
      );

      expect(firstChapter?.end, const Duration(seconds: 10));
      expect(lastChapter?.start, const Duration(seconds: 10));
      expect(lastChapter?.end, const Duration(milliseconds: 18500));
      expect(tracks.last.duration, const Duration(milliseconds: 8500));
      expect(requests, hasLength(2));
      expect(requests.map((request) => request.url.host), [
        'earaasmr.com',
        'v.weeab0o.xyz',
      ]);
    });

    test(
      'keeps the open Eara chapter when its HLS playlist cannot load',
      () async {
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/jp-asmr/tracks') {
            return http.Response('''
            {"trackTree":[{"id":"last","title":"Last.m4a","type":"audio",
              "streamUrl":"https://v.weeab0o.xyz/RJ01734892.m3u8#eara-chapter=10000,&file=Last.m4a"}]}
          ''', 200);
          }
          return http.Response('unavailable', 503);
        });
        final repository = EaraRepository(
          backendBaseUri: Uri.parse('https://earaasmr.com'),
          client: client,
        );

        final tracks = await repository.getTracks('RJ01734892');
        final chapter = EaraChapterReference.parse(
          Uri.parse(tracks.single.streamUrl!),
        );

        expect(requests, hasLength(2));
        expect(chapter?.end, isNull);
        expect(tracks.single.duration, isNull);
      },
    );

    test('builds the observed search route and maps search results', () async {
      late Uri requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(fixture('eara_search.json'), 200);
      });
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://earaasmr.com/base/'),
        client: client,
      );

      final page = await repository.search('  rain  ', limit: 20, offset: 3);

      expect(requested.host, 'earaasmr.com');
      expect(requested.path, '/base/api/jp-asmr/search');
      expect(requested.queryParameters, {
        'q': 'rain',
        'limit': '20',
        'offset': '3',
        'sort': 'release',
      });
      expect(page.limit, 20);
      expect(page.offset, 3);
      expect(page.total, 52);
      expect(page.items, hasLength(2));
      expect(page.items.first.sourceKey, 'eara');
      expect(page.items.first.sourceId, '731');
      expect(page.items.first.rj, 'RJ01234567');
      expect(page.items.first.title, 'Rainy Evening');
      expect(
        page.items.first.pageUrl,
        'https://japaneseasmr.com/work/RJ01234567',
      );
      expect(page.items.first.coverUrl, 'https://pic.weeabo0.xyz/cover.jpg');
      expect(page.items.first.metadataJson, contains('Quiet Circle'));
      expect(
        WorkCardMetadata.fromSourceWork(page.items.first)
            .valueFor(CardTagCategory.circle),
        'Quiet Circle',
      );
      expect(page.items.last.pageUrl, isNull);
      expect(page.items.last.coverUrl, isNull);
    });

    test('loads similar works from the Eara recommendation service', () async {
      late http.Request sent;
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://earaasmr.com'),
        client: MockClient((request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'rj': 'RJ00123456',
                  'title': 'Similar work',
                  'cvs': ['Voice One', 'Voice Two'],
                  'tags': ['Whispers', 'Sleep'],
                  'mainCoverUrl':
                      'https://pic.weeabo0.xyz/RJ00123456_img_main.jpg',
                },
                {'rj': 'invalid', 'title': 'Bad work'},
              ],
              'matchedSeedRjs': ['RJ00000042'],
              'limit': 12,
            }),
            200,
          );
        }),
      );

      final page = await repository.recommendations(
        seedRj: 'rj00000042',
        circle: 'Sample Circle',
        voiceActors: const ['Voice One'],
        tags: const ['Whispers', 'Sleep'],
      );

      expect(sent.method, 'POST');
      expect(
        sent.url,
        Uri.parse('https://earaasmr.com/api/asmr-one/recommendations'),
      );
      expect(sent.headers['x-listen-together-app'], 'asmr-client');
      expect(sent.headers['user-agent'], startsWith('asmr-client'));
      expect(sent.headers['x-listen-together-client-session-id'], isNotEmpty);
      expect(
        sent.headers['x-listen-together-device-fingerprint'],
        hasLength(64),
      );
      expect(jsonDecode(sent.body), {
        'seedRjs': ['RJ00000042'],
        'seedFeatures': [
          {
            'rj': 'RJ00000042',
            'circle': 'Sample Circle',
            'cvs': ['Voice One'],
            'tags': ['Whispers', 'Sleep'],
          },
        ],
        'excludeRjs': ['RJ00000042'],
        'limit': 12,
      });
      expect(page.items, hasLength(1));
      expect(page.items.single.sourceKey, 'eara');
      expect(page.items.single.sourceId, 'RJ00123456');
      expect(page.items.single.rj, 'RJ00123456');
      expect(page.items.single.title, 'Similar work');
      expect(page.items.single.tags, ['Whispers', 'Sleep']);
      expect(
        page.items.single.coverUrl,
        'https://pic.weeabo0.xyz/RJ00123456_img_main.jpg',
      );
    });

    test('looks up uppercase RJ and flattens nested tracks preserving unknown nodes', () async {
      late Uri requested;
      final client = MockClient((request) async {
        requested = request.url;
        return http.Response(fixture('eara_tracks.json'), 200);
      });
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.example/'),
        client: client,
      );

      final tracks = await repository.getTracks(' rj01234567 ');

      expect(requested.path, '/api/jp-asmr/tracks');
      expect(requested.queryParameters, {'rj': 'RJ01234567'});
      expect(tracks, hasLength(5));
      expect(tracks[0].trackKey, 'folder-1');
      expect(tracks[0].parentKey, isNull);
      expect(tracks[1].trackKey, 'track-1');
      expect(tracks[1].parentKey, 'folder-1');
      expect(tracks[1].duration, const Duration(milliseconds: 123500));
      expect(tracks[1].fileSizeBytes, 2048);
      expect(tracks[1].mimeType, 'audio/mpeg');
      expect(tracks[1].streamUrl, 'https://media.example/1.mp3');
      expect(tracks[2].type, 'brand_new');
      expect(tracks[2].parentKey, 'folder-1');
      expect(tracks[3].trackKey, 'child');
      expect(tracks[3].parentKey, 'future-node');
      expect(tracks[4].parentKey, isNull);
      expect(tracks[4].duration, const Duration(seconds: 4));
      expect(tracks[4].fileSizeBytes, 1536);
      expect((tracks[4] as dynamic).fileSizeBytes, 1536);
    });

    test('reports non-success responses clearly', () async {
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.example'),
        client: MockClient((_) async => http.Response('nope', 503)),
      );
      await expectLater(
        repository.search('rain'),
        throwsA(
          isA<HttpException>().having(
            (error) => error.message,
            'message',
            contains('Eara'),
          ),
        ),
      );
    });

    test(
      'uses the verified Eara host for search and track-tree requests',
      () async {
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/search')) {
            return http.Response('{"items":[],"total":0}', 200);
          }
          return http.Response('{"trackTree":[]}', 200);
        });
        final repository = EaraRepository(
          backendBaseUri: EaraRepository.defaultBackendBaseUri,
          client: client,
        );

        await repository.search('rain');
        await repository.getTracks('RJ01778894');

        expect(
          requests.map((request) => request.url.host),
          everyElement('earaasmr.com'),
        );
        expect(requests.map((request) => request.url.path), [
          '/api/jp-asmr/search',
          '/api/jp-asmr/tracks',
        ]);
        expect(
          requests.map((request) => request.followRedirects),
          everyElement(false),
        );
      },
    );

    test('rejects JapaneseASMR as an Eara API base', () {
      expect(
        () => EaraRepository(
          backendBaseUri: Uri.parse('https://japaneseasmr.com'),
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
        throwsArgumentError,
      );
      expect(
        () => EaraRepository(
          backendBaseUri: Uri.parse('https://api.japaneseasmr.com'),
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
        throwsArgumentError,
      );
    });

    test('does not follow an Eara API redirect to another host', () async {
      var requestCount = 0;
      var followsRedirects = true;
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://earaasmr.com'),
        client: MockClient((request) async {
          requestCount++;
          followsRedirects = request.followRedirects;
          return http.Response(
            '',
            302,
            headers: {
              'location': 'https://japaneseasmr.com/api/jp-asmr/search',
            },
          );
        }),
      );

      await expectLater(
        repository.search('rain'),
        throwsA(isA<HttpException>()),
      );
      expect(requestCount, 1);
      expect(followsRedirects, isFalse);
    });

    test('reports invalid JSON clearly', () async {
      final repository = EaraRepository(
        backendBaseUri: Uri.parse('https://backend.example'),
        client: MockClient((_) async => http.Response('{bad json', 200)),
      );
      await expectLater(
        repository.search('rain'),
        throwsA(isA<FormatException>()),
      );
    });

    test('labels malformed source responses as Eara', () {
      expect(
        () => const EaraParser().parseSearch('{}'),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Eara'),
          ),
        ),
      );
    });
  });
}
