import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/modules/mealie/mealie_service.dart';
import 'package:yahk/modules/mealie/models.dart';

class _FakeDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _FakeDioAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  group('MealieService', () {
    test('imageUrl builds correct path', () {
      final service = MealieService(
        baseUrl: 'http://mealie.local:9925',
        token: 'test',
      );
      expect(
        service.imageUrl('abc-123'),
        'http://mealie.local:9925/api/media/recipes/abc-123/images/min-original.webp',
      );
    });

    test('imageUrl strips trailing slash from baseUrl', () {
      final service = MealieService(
        baseUrl: 'http://mealie.local:9925/',
        token: 'test',
      );
      expect(
        service.imageUrl('abc'),
        'http://mealie.local:9925/api/media/recipes/abc/images/min-original.webp',
      );
    });

    test('getMealPlanRange fetches paginated items for date range', () async {
      RequestOptions? captured;
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          captured = opts;
          return _json(200, {
            'items': [
              {
                'id': 11,
                'date': '2026-12-10',
                'entryType': 'dinner',
                'recipe': {'id': 'r1', 'slug': 'tacos', 'name': 'Tacos'},
              },
            ],
          });
        });

      final service = MealieService(
        baseUrl: 'http://mealie.local:9925',
        token: 'tok',
        dio: dio,
      );
      final entries = await service.getMealPlanRange(
        DateTime(2026, 12, 10),
        DateTime(2026, 12, 16),
      );
      expect(captured?.queryParameters['start_date'], '2026-12-10');
      expect(captured?.queryParameters['end_date'], '2026-12-16');
      expect(entries, hasLength(1));
      expect(entries.first.id, 11);
      expect(entries.first.displayName, 'Tacos');
    });

    test('createMealPlanEntry maps Brunch to lunch with Brunch marker', () async {
      Map<String, dynamic>? sentBody;
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          sentBody = Map<String, dynamic>.from(opts.data as Map);
          return _json(201, {
            'id': 99,
            'date': '2026-12-13',
            'entryType': 'lunch',
            'text': 'Brunch',
            'recipe': {'id': 'r2', 'slug': 'waffles', 'name': 'Waffles'},
          });
        });

      final service = MealieService(
        baseUrl: 'http://mealie.local:9925',
        token: 'tok',
        dio: dio,
      );
      final entry = await service.createMealPlanEntry(
        date: DateTime(2026, 12, 13),
        slot: MealSlot.brunch,
        recipeId: 'r2',
      );
      expect(sentBody?['date'], '2026-12-13');
      expect(sentBody?['entryType'], 'lunch');
      expect(sentBody?['text'], 'Brunch');
      expect(sentBody?['recipeId'], 'r2');
      expect(entry?.slot, MealSlot.brunch);
      expect(entry?.slotLabel, 'Brunch');
    });

    test('getShoppingLists and addRecipeToShoppingList call Mealie endpoints',
        () async {
      final calls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          calls.add('${opts.method} ${opts.path}');
          if (opts.path.endsWith('/api/households/shopping/lists')) {
            return _json(200, {
              'items': [
                {'id': 'list-1', 'name': 'Groceries'},
              ],
            });
          }
          if (opts.path.endsWith('/list-1/recipe/r1')) {
            return _json(200, {});
          }
          return _json(404, {});
        });

      final service = MealieService(
        baseUrl: 'http://mealie.local:9925',
        token: 'tok',
        dio: dio,
      );
      final lists = await service.getShoppingLists();
      expect(lists, hasLength(1));
      expect(lists.first.name, 'Groceries');

      final added = await service.addRecipeToShoppingList(
        listId: 'list-1',
        recipeId: 'r1',
      );
      expect(added, isTrue);
      expect(calls, [
        'GET http://mealie.local:9925/api/households/shopping/lists',
        'POST http://mealie.local:9925/api/households/shopping/lists/list-1/recipe/r1',
      ]);
    });
  });
}
