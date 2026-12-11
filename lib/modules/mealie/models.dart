/// A recipe summary (from list/search endpoints).
class MealieRecipeSummary {
  final String id;
  final String slug;
  final String name;
  final String? description;
  final String? image;
  final int? totalTime;
  final int? rating;

  const MealieRecipeSummary({
    required this.id,
    required this.slug,
    required this.name,
    this.description,
    this.image,
    this.totalTime,
    this.rating,
  });

  factory MealieRecipeSummary.fromJson(Map<String, dynamic> json) {
    return MealieRecipeSummary(
      id: json['id'] as String? ?? '',
      slug: json['slug'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String?,
      image: json['image'] as String?,
      totalTime: _parseIsoDuration(json['totalTime'] as String?),
      rating: (json['rating'] as num?)?.round(),
    );
  }
}

/// Full recipe detail (from /api/recipes/{slug}).
class MealieRecipe {
  final String id;
  final String slug;
  final String name;
  final String? description;
  final String? image;
  final int? prepTime;
  final int? cookTime;
  final int? totalTime;
  final String? recipeYield;
  final List<MealieIngredient> ingredients;
  final List<MealieInstruction> instructions;

  const MealieRecipe({
    required this.id,
    required this.slug,
    required this.name,
    this.description,
    this.image,
    this.prepTime,
    this.cookTime,
    this.totalTime,
    this.recipeYield,
    this.ingredients = const [],
    this.instructions = const [],
  });

  factory MealieRecipe.fromJson(Map<String, dynamic> json) {
    return MealieRecipe(
      id: json['id'] as String? ?? '',
      slug: json['slug'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String?,
      image: json['image'] as String?,
      prepTime: _parseIsoDuration(json['prepTime'] as String?),
      cookTime: _parseIsoDuration(json['cookTime'] as String?),
      totalTime: _parseIsoDuration(json['totalTime'] as String?),
      recipeYield: json['recipeYield'] as String?,
      ingredients: (json['recipeIngredient'] as List<dynamic>?)
              ?.map((e) => MealieIngredient.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      instructions: (json['recipeInstructions'] as List<dynamic>?)
              ?.map((e) => MealieInstruction.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

class MealieIngredient {
  final String display;
  final bool isFood;

  const MealieIngredient({required this.display, this.isFood = true});

  factory MealieIngredient.fromJson(Map<String, dynamic> json) {
    return MealieIngredient(
      display: json['display'] as String? ?? json['note'] as String? ?? '',
      isFood: json['isFood'] as bool? ?? true,
    );
  }
}

class MealieInstruction {
  final String text;

  const MealieInstruction({required this.text});

  factory MealieInstruction.fromJson(Map<String, dynamic> json) {
    return MealieInstruction(
      text: json['text'] as String? ?? '',
    );
  }
}

/// Meal slots supported by YAHK's Mealie meal planner.
///
/// Mealie's REST API `PlanEntryType` enum accepts `breakfast`, `lunch`,
/// `dinner`, `side`, `snack`, `drink`, and `dessert`. `brunch` maps safely
/// onto `lunch` with a `'Brunch'` note marker so Mealie never rejects it while
/// YAHK renders it distinctly as Brunch.
enum MealSlot {
  breakfast('Breakfast', 'breakfast'),
  brunch('Brunch', 'lunch'),
  lunch('Lunch', 'lunch'),
  dinner('Dinner', 'dinner'),
  snack('Snack', 'snack');

  final String label;
  final String apiEntryType;

  const MealSlot(this.label, this.apiEntryType);

  /// Display order for sorting entries within a day.
  int get sortOrder => index;

  /// Resolves a [MealieMealPlanEntry] to its matching [MealSlot] (defaulting
  /// unknown Mealie types like `side`/`dessert` to `snack` or `dinner`).
  static MealSlot fromEntry(MealieMealPlanEntry entry) {
    final t = entry.entryType.toLowerCase();
    if (t == 'breakfast') return MealSlot.breakfast;
    if (t == 'lunch') {
      if ((entry.text ?? '').trim().toLowerCase() == 'brunch') {
        return MealSlot.brunch;
      }
      return MealSlot.lunch;
    }
    if (t == 'dinner') return MealSlot.dinner;
    return MealSlot.snack;
  }
}

/// Formats a [DateTime] as Mealie's `YYYY-MM-DD` date string.
String formatMealieDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// A duration parsed from a recipe instruction step (e.g. "25 minutes").
class RecipeStepDuration {
  final Duration duration;
  final String label;

  const RecipeStepDuration({required this.duration, required this.label});
}

/// Extracts tappable timer durations from a recipe instruction string
/// (e.g. "bake for 25 minutes", "simmer 1 hr 15 min", "sear 45 seconds").
List<RecipeStepDuration> extractStepDurations(String text) {
  final found = <RecipeStepDuration>[];
  final seenSeconds = <int>{};

  // Match compound "1 hour 30 minutes" / "1 hr 15 min" first.
  final compound = RegExp(
    r'\b(\d+)\s*(?:hours?|hrs?)\s*(?:and\s*)?(\d+)\s*(?:minutes?|mins?)\b',
    caseSensitive: false,
  );
  final consumedRanges = <(int, int)>[];
  for (final m in compound.allMatches(text)) {
    final h = int.tryParse(m.group(1) ?? '') ?? 0;
    final mins = int.tryParse(m.group(2) ?? '') ?? 0;
    final dur = Duration(hours: h, minutes: mins);
    if (dur.inSeconds > 0 && seenSeconds.add(dur.inSeconds)) {
      found.add(RecipeStepDuration(duration: dur, label: '${h}h ${mins}m'));
      consumedRanges.add((m.start, m.end));
    }
  }

  // Match single units: "25 minutes", "10-15 min" (takes the upper bound or first),
  // "2 hours", "45 seconds".
  final single = RegExp(
    r'\b(\d+)(?:\s*[-–to]+\s*(\d+))?\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?)\b',
    caseSensitive: false,
  );
  for (final m in single.allMatches(text)) {
    final overlaps =
        consumedRanges.any((r) => m.start < r.$2 && m.end > r.$1);
    if (overlaps) continue;
    final first = int.tryParse(m.group(1) ?? '') ?? 0;
    final second = int.tryParse(m.group(2) ?? '');
    final value = second ?? first;
    final unit = (m.group(3) ?? '').toLowerCase();
    if (value <= 0) continue;
    Duration dur;
    String label;
    if (unit.startsWith('h')) {
      dur = Duration(hours: value);
      label = '${value}h';
    } else if (unit.startsWith('m')) {
      dur = Duration(minutes: value);
      label = '${value}m';
    } else {
      dur = Duration(seconds: value);
      label = '${value}s';
    }
    if (dur.inSeconds > 0 &&
        dur.inHours <= 24 &&
        seenSeconds.add(dur.inSeconds)) {
      found.add(RecipeStepDuration(duration: dur, label: label));
    }
  }

  return found;
}

/// A household shopping list in Mealie.
class MealieShoppingList {
  final String id;
  final String name;

  const MealieShoppingList({required this.id, required this.name});

  factory MealieShoppingList.fromJson(Map<String, dynamic> json) {
    return MealieShoppingList(
      id: json['id']?.toString() ?? '',
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : 'Shopping List',
    );
  }
}

class MealieMealPlanEntry {
  final int? id;
  final DateTime? date;
  final String entryType;
  /// For "custom" meal-plan entries that aren't linked to a saved recipe.
  /// Mealie returns these with `recipe: null` and a free-form `title`.
  final String? title;
  /// Optional notes attached to the entry.
  final String? text;
  final MealieRecipeSummary? recipe;

  const MealieMealPlanEntry({
    this.id,
    this.date,
    required this.entryType,
    this.title,
    this.text,
    this.recipe,
  });

  /// Effective display name — prefers the linked recipe, falls back to
  /// the custom `title` string. Returns empty if neither is present.
  String get displayName => recipe?.name ?? title ?? '';

  /// True when this entry has either a linked recipe or a custom title.
  bool get hasContent =>
      recipe != null || (title != null && title!.isNotEmpty);

  /// `YYYY-MM-DD` key for grouping entries by day.
  String get dateKey => date != null ? formatMealieDate(date!) : '';

  /// Human-friendly meal slot label (e.g., "Breakfast", "Brunch", "Dinner").
  String get slotLabel {
    if (entryType.toLowerCase() == 'lunch' &&
        (text ?? '').trim().toLowerCase() == 'brunch') {
      return 'Brunch';
    }
    if (entryType.isEmpty) return 'Meal';
    return entryType[0].toUpperCase() + entryType.substring(1).toLowerCase();
  }

  MealSlot get slot => MealSlot.fromEntry(this);

  factory MealieMealPlanEntry.fromJson(Map<String, dynamic> json) {
    final recipeJson = json['recipe'] as Map<String, dynamic>?;
    final rawTitle = json['title'] as String?;
    final rawText = json['text'] as String?;
    final rawDate = json['date'] as String?;
    final rawId = json['id'];
    return MealieMealPlanEntry(
      id: rawId is int ? rawId : int.tryParse(rawId?.toString() ?? ''),
      date: rawDate != null ? DateTime.tryParse(rawDate) : null,
      entryType: json['entryType'] as String? ?? '',
      title: (rawTitle != null && rawTitle.isNotEmpty) ? rawTitle : null,
      text: (rawText != null && rawText.isNotEmpty) ? rawText : null,
      recipe: recipeJson != null ? MealieRecipeSummary.fromJson(recipeJson) : null,
    );
  }
}

class MealieCategory {
  final String name;
  final String slug;

  const MealieCategory({required this.name, required this.slug});

  factory MealieCategory.fromJson(Map<String, dynamic> json) {
    return MealieCategory(
      name: json['name'] as String? ?? '',
      slug: json['slug'] as String? ?? '',
    );
  }
}

/// Parses ISO 8601 duration (e.g., "PT30M", "PT1H15M") to minutes.
int? _parseIsoDuration(String? iso) {
  if (iso == null || iso.isEmpty) return null;
  final match = RegExp(r'PT(?:(\d+)H)?(?:(\d+)M)?').firstMatch(iso);
  if (match == null) return null;
  final hours = int.tryParse(match.group(1) ?? '') ?? 0;
  final minutes = int.tryParse(match.group(2) ?? '') ?? 0;
  return hours * 60 + minutes;
}
