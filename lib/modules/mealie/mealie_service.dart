import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../config/hub_config.dart';
import '../../utils/logger.dart';
import 'models.dart';

class MealieService {
  final Dio _dio;
  final String _baseUrl;

  MealieService({required String baseUrl, required String token, Dio? dio})
      : _baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _dio = dio ??
            Dio(BaseOptions(
              headers: {
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
              },
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
            ));

  Future<List<MealieMealPlanEntry>> getMealPlanToday() async {
    try {
      final response = await _dio.get('$_baseUrl/api/households/mealplans/today');
      final list = response.data as List<dynamic>? ?? [];
      return list
          .map((e) => MealieMealPlanEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch meal plan: $e');
      return [];
    }
  }

  /// Fetches household meal plan entries between [start] and [end] inclusive.
  Future<List<MealieMealPlanEntry>> getMealPlanRange(
    DateTime start,
    DateTime end,
  ) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/api/households/mealplans',
        queryParameters: {
          'start_date': formatMealieDate(start),
          'end_date': formatMealieDate(end),
          'perPage': 100,
          'orderBy': 'date',
          'orderDirection': 'asc',
        },
      );
      final data = response.data;
      final items = data is Map<String, dynamic>
          ? (data['items'] as List<dynamic>? ?? const [])
          : (data is List<dynamic> ? data : const []);
      return items
          .map((e) => MealieMealPlanEntry.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch meal plan range: $e');
      return [];
    }
  }

  /// Assigns a recipe (or custom title) to [date] in [slot].
  Future<MealieMealPlanEntry?> createMealPlanEntry({
    required DateTime date,
    required MealSlot slot,
    String? recipeId,
    String? title,
    String? text,
  }) async {
    try {
      final note = slot == MealSlot.brunch
          ? ((text != null && text.trim().isNotEmpty) ? text.trim() : 'Brunch')
          : (text ?? '');
      final payload = <String, dynamic>{
        'date': formatMealieDate(date),
        'entryType': slot.apiEntryType,
        'title': title ?? '',
        'text': note,
        if (recipeId != null && recipeId.isNotEmpty) 'recipeId': recipeId,
      };
      final response = await _dio.post(
        '$_baseUrl/api/households/mealplans',
        data: payload,
      );
      if (response.data is Map<String, dynamic>) {
        return MealieMealPlanEntry.fromJson(
          response.data as Map<String, dynamic>,
        );
      }
      return null;
    } catch (e) {
      Log.e('Mealie', 'Failed to create meal plan entry: $e');
      return null;
    }
  }

  /// Asks Mealie to pick a random recipe for [date] and [slot].
  Future<MealieMealPlanEntry?> createRandomMealPlanEntry({
    required DateTime date,
    required MealSlot slot,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/api/households/mealplans/random',
        data: {
          'date': formatMealieDate(date),
          'entryType': slot.apiEntryType,
        },
      );
      if (response.data is Map<String, dynamic>) {
        return MealieMealPlanEntry.fromJson(
          response.data as Map<String, dynamic>,
        );
      }
      return null;
    } catch (e) {
      Log.e('Mealie', 'Failed to create random meal plan entry: $e');
      return null;
    }
  }

  /// Removes a meal plan entry by its Mealie numeric ID.
  Future<bool> deleteMealPlanEntry(int id) async {
    try {
      await _dio.delete('$_baseUrl/api/households/mealplans/$id');
      return true;
    } catch (e) {
      Log.e('Mealie', 'Failed to delete meal plan entry $id: $e');
      return false;
    }
  }

  /// Lists household shopping lists.
  Future<List<MealieShoppingList>> getShoppingLists() async {
    try {
      final response = await _dio.get(
        '$_baseUrl/api/households/shopping/lists',
        queryParameters: {'perPage': 50},
      );
      final data = response.data as Map<String, dynamic>?;
      final items = data?['items'] as List<dynamic>? ?? const [];
      return items
          .map((e) => MealieShoppingList.fromJson(e as Map<String, dynamic>))
          .where((l) => l.id.isNotEmpty)
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch shopping lists: $e');
      return [];
    }
  }

  /// Adds all ingredients from [recipeId] to the Mealie shopping list [listId].
  Future<bool> addRecipeToShoppingList({
    required String listId,
    required String recipeId,
    double scale = 1,
  }) async {
    try {
      await _dio.post(
        '$_baseUrl/api/households/shopping/lists/$listId/recipe/$recipeId',
        data: {'recipeIncrementQuantity': scale},
      );
      return true;
    } catch (e) {
      Log.e('Mealie', 'Failed to add recipe $recipeId to list $listId: $e');
      return false;
    }
  }

  Future<List<MealieRecipeSummary>> searchRecipes(String query) async {
    try {
      final response = await _dio.get('$_baseUrl/api/recipes', queryParameters: {
        'search': query,
        'perPage': 20,
      });
      final data = response.data as Map<String, dynamic>?;
      final items = data?['items'] as List<dynamic>? ?? [];
      return items
          .map((e) => MealieRecipeSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Search failed: $e');
      return [];
    }
  }

  Future<MealieRecipe?> getRecipe(String slug) async {
    try {
      final response = await _dio.get('$_baseUrl/api/recipes/$slug');
      return MealieRecipe.fromJson(response.data as Map<String, dynamic>);
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch recipe $slug: $e');
      return null;
    }
  }

  Future<List<MealieRecipeSummary>> getRecipes({String? categorySlug}) async {
    try {
      final params = <String, dynamic>{'perPage': 30};
      if (categorySlug != null) {
        params['categories'] = categorySlug;
      }
      final response =
          await _dio.get('$_baseUrl/api/recipes', queryParameters: params);
      final data = response.data as Map<String, dynamic>?;
      final items = data?['items'] as List<dynamic>? ?? [];
      return items
          .map((e) => MealieRecipeSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch recipes: $e');
      return [];
    }
  }

  Future<List<MealieCategory>> getCategories() async {
    try {
      final response = await _dio.get('$_baseUrl/api/organizers/categories');
      final data = response.data as Map<String, dynamic>?;
      final items = data?['items'] as List<dynamic>? ?? [];
      return items
          .map((e) =>
              MealieCategory.fromJson(e as Map<String, dynamic>))
          .where((cat) => cat.name.isNotEmpty)
          .toList();
    } catch (e) {
      Log.e('Mealie', 'Failed to fetch categories: $e');
      return [];
    }
  }

  String imageUrl(String recipeId) =>
      '$_baseUrl/api/media/recipes/$recipeId/images/min-original.webp';

  void dispose() => _dio.close();
}

final mealieServiceProvider = Provider<MealieService?>((ref) {
  final creds = ref.watch(hubConfigProvider.select(
    (c) => (c.mealieUrl, c.mealieToken),
  ));
  final (url, token) = creds;
  if (url.isEmpty || token.isEmpty) return null;
  final service = MealieService(baseUrl: url, token: token);
  ref.onDispose(service.dispose);
  return service;
});

/// Shared today's meal plan provider so Calendar and Recipes stay in sync.
final mealieTodayMealPlanProvider =
    FutureProvider<List<MealieMealPlanEntry>>((ref) async {
  final service = ref.watch(mealieServiceProvider);
  if (service == null) return const [];
  final entries = await service.getMealPlanToday();
  return entries.where((e) => e.hasContent).toList()
    ..sort((a, b) => a.slot.sortOrder.compareTo(b.slot.sortOrder));
});
