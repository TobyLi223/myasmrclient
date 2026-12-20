import 'package:flutter_test/flutter_test.dart';

import 'package:asmr_client/domain/global_keyword_filter.dart';

void main() {
  group('GlobalKeywordFilter', () {
    test('matches typed tags only against tag values', () {
      final filter = GlobalKeywordFilter.parse(r'$-t:Sleep Aid$');

      expect(filter.matches(tags: ['Sleep Aid']), isTrue);
      expect(filter.matches(tags: ['sleep aid']), isTrue);
      expect(filter.matches(title: 'Sleep Aid for bedtime'), isFalse);
    });

    test('matches circle and voice actor tokens in their own fields', () {
      final filter = GlobalKeywordFilter.parse(
        r'$-c:Quiet Circle$ $-v:Sample Voice$',
      );

      expect(
        filter.matches(
          circles: ['Quiet Circle'],
          voiceActors: ['Sample Voice'],
        ),
        isTrue,
      );
      expect(
        filter.matches(circles: ['Quiet Circle'], voiceActors: ['Other Voice']),
        isFalse,
      );
      expect(filter.matches(title: 'Quiet Circle Sample Voice'), isFalse);
    });

    test('requires each plain search word to match searchable work text', () {
      final filter = GlobalKeywordFilter.parse('Binaural whisper');

      expect(
        filter.matches(title: 'A BINAURAL recording', tags: ['whisper']),
        isTrue,
      );
      expect(filter.matches(title: 'Binaural ambience'), isFalse);
    });

    test('unescapes a dollar sign in raw text', () {
      final filter = GlobalKeywordFilter.parse(r'sound$-effect');

      expect(filter.matches(title: 'Sound\$Effect Collection'), isTrue);
      expect(filter.matches(title: 'Sound Effect Collection'), isFalse);
    });

    test('an empty filter matches every work', () {
      expect(GlobalKeywordFilter.parse(' \t\n').matches(), isTrue);
    });
  });
}
