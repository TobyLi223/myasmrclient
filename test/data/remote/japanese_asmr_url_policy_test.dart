import 'package:asmr_client/data/remote/japanese_asmr_url_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses the supported archive query contract', () {
    final query = JapaneseAsmrArchiveQuery.tryParse(
      Uri.parse(
        'https://japaneseasmr.com/?s=%E8%80%B3%E3%81%8B%E3%81%8D'
        '&orderby=date&order=desc&date=week',
      ),
    );

    expect(query, isNotNull);
    expect(query!.search, '耳かき');
    expect(query.orderBy, 'date');
    expect(query.order, 'desc');
    expect(query.date, 'week');
    expect(query.queryParameters, {
      's': '耳かき',
      'orderby': 'date',
      'order': 'desc',
      'date': 'week',
    });
  });

  test('allows root, taxonomy, and paged archive query URLs', () {
    for (final url in [
      'https://japaneseasmr.com/?s=',
      'https://japaneseasmr.com/?s=%E8%80%B3%E3%81%8B%E3%81%8D',
      'https://japaneseasmr.com/page/2/?s=%E8%80%B3%E3%81%8B%E3%81%8D',
      'https://japaneseasmr.com/page/3/?orderby=rand&order=asc',
      'https://japaneseasmr.com/tag/whispering/?s=%E8%80%B3%E3%81%8B%E3%81%8D'
          '&orderby=title',
      'https://japaneseasmr.com/category/rating/r-15/page/2/?date=month',
    ]) {
      expect(isJapaneseAsmrArchiveUri(Uri.parse(url)), isTrue, reason: url);
    }
  });

  test('rejects unknown, duplicated, or empty non-search query values', () {
    for (final url in [
      'https://japaneseasmr.com/?q=耳かき',
      'https://japaneseasmr.com/?s=耳かき&sort=new',
      'https://japaneseasmr.com/page/2/?s=耳かき&page=2',
      'https://japaneseasmr.com/?orderby=published',
      'https://japaneseasmr.com/?order=up',
      'https://japaneseasmr.com/?date=today',
      'https://japaneseasmr.com/?orderby=',
      'https://japaneseasmr.com/?order=',
      'https://japaneseasmr.com/?date=',
      'https://japaneseasmr.com/?s=one&s=two',
      'https://japaneseasmr.com/?',
      'https://japaneseasmr.com/tag/whispering/?q=耳かき',
    ]) {
      expect(isJapaneseAsmrArchiveUri(Uri.parse(url)), isFalse, reason: url);
    }
  });
}
