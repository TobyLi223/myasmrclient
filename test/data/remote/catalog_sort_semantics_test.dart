import 'dart:convert';

import 'package:asmr_client/data/remote/asmr_one_repository.dart';
import 'package:asmr_client/domain/catalog_filters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'release and collection requests return rows ordered by their own date',
    () async {
      final responses = <String, List<Map<String, Object>>>{
        'release:asc': [
          _work(19945, '2004-01-05', '2004-01-05'),
          _work(14311, '2004-10-03', '2004-10-03'),
        ],
        'release:desc': [
          _work(1699648, '2026-10-02', '2026-10-19'),
          _work(1714306, '2026-10-01', '2026-10-01'),
        ],
        'create_date:asc': [
          _work(15529, '2005-01-16', '2021-06-12'),
          _work(16073, '2005-03-05', '2021-06-13'),
        ],
        'create_date:desc': [
          _work(1683351, '2026-10-02', '2026-11-01'),
          _work(1707990, '2026-10-01', '2026-10-31'),
        ],
      };
      final requests = <http.Request>[];
      final repository = AsmrOneRepository(
        baseUri: Uri.parse('https://api.test'),
        client: MockClient((request) async {
          requests.add(request);
          final key =
              '${request.url.queryParameters['order']}:'
              '${request.url.queryParameters['sort']}';
          final works = responses[key];
          if (works == null) return http.Response('unsupported order', 400);
          return http.Response(
            jsonEncode({
              'works': works,
              'pagination': {
                'currentPage': 1,
                'pageSize': 20,
                'totalCount': works.length,
              },
            }),
            200,
          );
        }),
      );
      final cases = [
        (
          option: CatalogSortOption.releaseDate,
          direction: SortDirection.ascending,
          apiOrder: 'release',
          apiSort: 'asc',
          responseField: 'release',
          ids: ['19945', '14311'],
          values: ['2004-01-05', '2004-10-03'],
        ),
        (
          option: CatalogSortOption.releaseDate,
          direction: SortDirection.descending,
          apiOrder: 'release',
          apiSort: 'desc',
          responseField: 'release',
          ids: ['1699648', '1714306'],
          values: ['2026-10-02', '2026-10-01'],
        ),
        (
          option: CatalogSortOption.collectionDate,
          direction: SortDirection.ascending,
          apiOrder: 'create_date',
          apiSort: 'asc',
          responseField: 'create_date',
          ids: ['15529', '16073'],
          values: ['2021-06-12', '2021-06-13'],
        ),
        (
          option: CatalogSortOption.collectionDate,
          direction: SortDirection.descending,
          apiOrder: 'create_date',
          apiSort: 'desc',
          responseField: 'create_date',
          ids: ['1683351', '1707990'],
          values: ['2026-11-01', '2026-10-31'],
        ),
      ];

      for (final testCase in cases) {
        final requestCount = requests.length;
        final page = await repository.listPublicWorks(
          filters: CatalogFilters(
            sort: testCase.option,
            direction: testCase.direction,
          ),
        );

        expect(requests, hasLength(requestCount + 1));
        expect(requests.last.url.queryParameters['order'], testCase.apiOrder);
        expect(requests.last.url.queryParameters['sort'], testCase.apiSort);
        expect(page.items.map((work) => work.sourceId), testCase.ids);
        expect(
          page.items.map(
            (work) =>
                (jsonDecode(work.metadataJson!) as Map)[testCase.responseField],
          ),
          testCase.values,
        );
      }
    },
  );
}

Map<String, Object> _work(int id, String release, String collectionDate) => {
  'id': id,
  'original_workno': 'RJ${id.toString().padLeft(8, '0')}',
  'title': 'Work $id',
  'release': release,
  'create_date': collectionDate,
};
