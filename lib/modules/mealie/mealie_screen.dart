import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../services/toast_service.dart';
import '../../widgets/themed_background.dart';
import '../../widgets/yahk_empty_mascot.dart';
import 'cook_mode_screen.dart';
import 'meal_plan_assign_dialog.dart';
import 'mealie_service.dart';
import 'models.dart';

enum _MealieTab { recipes, mealPlan }

class MealieScreen extends ConsumerStatefulWidget {
  const MealieScreen({super.key});

  @override
  ConsumerState<MealieScreen> createState() => _MealieScreenState();
}

class _MealieScreenState extends ConsumerState<MealieScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  _MealieTab _activeTab = _MealieTab.recipes;
  MealieRecipe? _selectedRecipe;
  List<MealieMealPlanEntry> _weekPlan = [];
  List<MealieRecipeSummary> _recipes = [];
  List<MealieRecipeSummary> _searchResults = [];
  List<MealieCategory> _categories = [];
  String? _activeCategory;
  bool _loading = false;
  bool _addingToList = false;
  late DateTime _selectedPlanDay;
  final Set<int> _checkedIngredients = {};
  Timer? _searchDebounce;
  final _searchController = TextEditingController();

  DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  List<MealieRecipeSummary> get _displayedRecipes =>
      _searchController.text.isNotEmpty ? _searchResults : _recipes;

  List<MealieMealPlanEntry> _entriesForDay(DateTime day) {
    final key = formatMealieDate(day);
    final entries = _weekPlan
        .where((e) =>
            e.hasContent &&
            (e.dateKey == key ||
                (e.dateKey.isEmpty && key == formatMealieDate(_today))))
        .toList()
      ..sort((a, b) => a.slot.sortOrder.compareTo(b.slot.sortOrder));
    return entries;
  }

  @override
  void initState() {
    super.initState();
    _selectedPlanDay = _today;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadInitialData());
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    setState(() => _loading = true);
    final start = _today;
    final end = start.add(const Duration(days: 6));
    final results = await Future.wait([
      service.getMealPlanRange(start, end),
      service.getCategories(),
      service.getRecipes(),
    ]);
    if (mounted) {
      setState(() {
        _weekPlan = results[0] as List<MealieMealPlanEntry>;
        _categories = results[1] as List<MealieCategory>;
        _recipes = results[2] as List<MealieRecipeSummary>;
        _loading = false;
      });
    }
  }

  Future<void> _refreshMealPlan() async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    final start = _today;
    final end = start.add(const Duration(days: 6));
    final plan = await service.getMealPlanRange(start, end);
    ref.invalidate(mealieTodayMealPlanProvider);
    if (mounted) {
      setState(() => _weekPlan = plan);
    }
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    if (query.trim().isEmpty) {
      setState(() {
        _searchResults = [];
        _activeCategory = null;
      });
      return;
    }
    setState(() => _activeCategory = null);
    _searchDebounce = Timer(const Duration(milliseconds: 280), () async {
      final service = ref.read(mealieServiceProvider);
      if (service == null) return;
      final results = await service.searchRecipes(query.trim());
      if (mounted) {
        setState(() => _searchResults = results);
      }
    });
  }

  Future<void> _filterByCategory(MealieCategory? category) async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    _searchController.clear();
    _searchDebounce?.cancel();
    setState(() {
      _activeCategory = category?.slug;
      _searchResults = [];
      _loading = true;
    });
    final results = category != null
        ? await service.getRecipes(categorySlug: category.slug)
        : await service.getRecipes();
    if (mounted) {
      setState(() {
        _recipes = results;
        _loading = false;
      });
    }
  }

  Future<void> _selectRecipe(String slug) async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    setState(() => _loading = true);
    final recipe = await service.getRecipe(slug);
    if (mounted) {
      setState(() {
        _selectedRecipe = recipe;
        _checkedIngredients.clear();
        _loading = false;
      });
    }
  }

  Future<void> _assignRecipeToMealPlan({
    required String recipeId,
    required String recipeName,
    DateTime? initialDate,
    MealSlot initialSlot = MealSlot.dinner,
  }) async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    final pick = await showAssignMealDialog(
      context,
      recipeName: recipeName,
      initialDate: initialDate ?? _selectedPlanDay,
      initialSlot: initialSlot,
    );
    if (pick == null || !mounted) return;

    final created = await service.createMealPlanEntry(
      date: pick.date,
      slot: pick.slot,
      recipeId: recipeId,
    );
    if (!mounted) return;
    if (created != null) {
      await _refreshMealPlan();
      final dayLabel = _friendlyDayLabel(pick.date);
      ref.read(toastProvider.notifier).show(
            'Planned "$recipeName" for ${pick.slot.label} ($dayLabel)',
          );
    } else {
      ref.read(toastProvider.notifier).show('Could not save meal plan entry');
    }
  }

  Future<void> _surpriseMe(DateTime day, MealSlot slot) async {
    final service = ref.read(mealieServiceProvider);
    if (service == null) return;
    final entry = await service.createRandomMealPlanEntry(
      date: day,
      slot: slot,
    );
    if (!mounted) return;
    if (entry != null) {
      await _refreshMealPlan();
      final name = entry.displayName.isNotEmpty ? entry.displayName : 'a recipe';
      ref.read(toastProvider.notifier).show(
            'Picked "$name" for ${slot.label}',
          );
    } else {
      ref.read(toastProvider.notifier).show('Could not pick a random recipe');
    }
  }

  Future<void> _removePlanEntry(MealieMealPlanEntry entry) async {
    final id = entry.id;
    final service = ref.read(mealieServiceProvider);
    if (id == null || service == null) return;
    final ok = await service.deleteMealPlanEntry(id);
    if (!mounted) return;
    if (ok) {
      await _refreshMealPlan();
      ref.read(toastProvider.notifier).show('Removed from meal plan');
    }
  }

  Future<void> _addRecipeToShoppingList(MealieRecipe recipe) async {
    final service = ref.read(mealieServiceProvider);
    if (service == null || _addingToList) return;
    setState(() => _addingToList = true);
    try {
      final lists = await service.getShoppingLists();
      if (!mounted) return;
      if (lists.isEmpty) {
        ref.read(toastProvider.notifier).show(
              'No shopping lists found in Mealie',
            );
        return;
      }

      MealieShoppingList? chosen;
      if (lists.length == 1) {
        chosen = lists.first;
      } else {
        chosen = await showDialog<MealieShoppingList>(
          context: context,
          builder: (ctx) {
            final c = ctx.yahkColors;
            return SimpleDialog(
              backgroundColor: c.raised,
              title: Text(
                'Add ingredients to list',
                style: TextStyle(color: c.text),
              ),
              children: [
                for (final l in lists)
                  SimpleDialogOption(
                    onPressed: () => Navigator.of(ctx).pop(l),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Icon(Icons.shopping_cart_outlined,
                              size: 18, color: c.accentText),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l.name,
                              style: TextStyle(
                                color: c.text,
                                fontSize: YahkFont.body,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      }
      if (chosen == null || !mounted) return;

      final ok = await service.addRecipeToShoppingList(
        listId: chosen.id,
        recipeId: recipe.id,
      );
      if (!mounted) return;
      ref.read(toastProvider.notifier).show(
            ok
                ? 'Added ingredients to "${chosen.name}"'
                : 'Could not add ingredients to shopping list',
          );
    } finally {
      if (mounted) setState(() => _addingToList = false);
    }
  }

  Future<void> _openCookMode(MealieRecipe recipe) async {
    final updated = await Navigator.of(context).push<Set<int>>(
      MaterialPageRoute(
        builder: (_) => MealieCookModeScreen(
          recipe: recipe,
          initialCheckedIngredients: _checkedIngredients,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _checkedIngredients
          ..clear()
          ..addAll(updated);
      });
    }
  }

  String _friendlyDayLabel(DateTime d) {
    final diff = d.difference(_today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    return '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final service = ref.watch(mealieServiceProvider);
    final c = context.yahkColors;

    return ThemedBackground.photo(
      strength: TintStrength.medium,
      child: service == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const YahkEmptyMascot(YahkEmptyMascotKind.recipes),
                  const SizedBox(height: YahkSpacing.x3),
                  Text(
                    'Recipes not configured',
                    style: TextStyle(
                      fontSize: YahkFont.bodyLg,
                      color: c.textMuted,
                    ),
                  ),
                  const SizedBox(height: YahkSpacing.x2),
                  Text(
                    'Add your Mealie URL and token in Settings',
                    style: TextStyle(
                      fontSize: 14,
                      color: c.textMuted,
                    ),
                  ),
                ],
              ),
            )
          : _selectedRecipe != null
              ? _buildRecipeDetail(service)
              : _buildMainView(service),
    );
  }

  // ---------------------------------------------------------------------------
  // Top header + tab switcher
  // ---------------------------------------------------------------------------

  Widget _buildMainView(MealieService service) {
    final c = context.yahkColors;
    final plannedCount = _weekPlan.where((e) => e.hasContent).length;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              YahkSpacing.x5,
              YahkSpacing.x4,
              YahkSpacing.x5,
              YahkSpacing.x2,
            ),
            child: Row(
              children: [
                // Segmented switcher: Recipes | Meal Plan
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: c.raised,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: c.inkAt(0.1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildTabPill(
                        tab: _MealieTab.recipes,
                        icon: Icons.restaurant_menu,
                        label: 'Recipes',
                        c: c,
                      ),
                      _buildTabPill(
                        tab: _MealieTab.mealPlan,
                        icon: Icons.calendar_view_week,
                        label: plannedCount > 0
                            ? 'Meal Plan ($plannedCount)'
                            : 'Meal Plan',
                        c: c,
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: _loading ? null : _loadInitialData,
                  icon: Icon(Icons.refresh, color: c.textSecondary),
                  tooltip: 'Refresh Mealie',
                ),
              ],
            ),
          ),
          Expanded(
            child: _activeTab == _MealieTab.recipes
                ? _buildRecipesTab(service)
                : _buildMealPlanTab(service),
          ),
        ],
      ),
    );
  }

  Widget _buildTabPill({
    required _MealieTab tab,
    required IconData icon,
    required String label,
    required YahkColors c,
  }) {
    final active = _activeTab == tab;
    return InkWell(
      onTap: () => setState(() => _activeTab = tab),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: active ? c.accentFill : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? c.onAccent : c.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? c.onAccent : c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Recipes tab
  // ---------------------------------------------------------------------------

  Widget _buildRecipesTab(MealieService service) {
    final c = context.yahkColors;
    final token = ref.read(hubConfigProvider).mealieToken;
    final todayEntries = _entriesForDay(_today);

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 960
            ? 4
            : (constraints.maxWidth >= 640 ? 3 : 2);
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                YahkSpacing.x5,
                YahkSpacing.x2,
                YahkSpacing.x5,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Today's Menu strip
                    if (todayEntries.isNotEmpty) ...[
                      Row(
                        children: [
                          Text(
                            "Today's Menu",
                            style: TextStyle(
                              fontSize: YahkFont.title,
                              fontWeight: FontWeight.w600,
                              color: c.text,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () =>
                                setState(() => _activeTab = _MealieTab.mealPlan),
                            child: Text(
                              'Full week →',
                              style: TextStyle(
                                color: c.accentText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: YahkSpacing.x2),
                      SizedBox(
                        height: 156,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: todayEntries.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: YahkSpacing.x3),
                          itemBuilder: (context, index) => _buildTodayMenuCard(
                              todayEntries[index], service, token),
                        ),
                      ),
                      const SizedBox(height: YahkSpacing.x5),
                    ],

                    // Search bar
                    TextField(
                      controller: _searchController,
                      onChanged: _onSearchChanged,
                      style: TextStyle(color: c.text),
                      decoration: InputDecoration(
                        prefixIcon: Icon(Icons.search, color: c.textMuted),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  _searchController.clear();
                                  _onSearchChanged('');
                                },
                                icon: Icon(Icons.close,
                                    color: c.textMuted, size: 18),
                              )
                            : null,
                        hintText: 'Search recipes…',
                        hintStyle: TextStyle(color: c.textMuted),
                        filled: true,
                        fillColor: c.raised,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.inkAt(0.1)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.inkAt(0.1)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: c.accent),
                        ),
                      ),
                    ),
                    const SizedBox(height: YahkSpacing.x3),

                    // Category pills
                    if (_categories.isNotEmpty) ...[
                      SizedBox(
                        height: 38,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _categories.length + 1,
                          separatorBuilder: (_, _) =>
                              const SizedBox(width: YahkSpacing.x2),
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              final isAll = _activeCategory == null;
                              return FilterChip(
                                label: const Text('All'),
                                selected: isAll,
                                onSelected: (_) => _filterByCategory(null),
                                selectedColor: c.accentFill,
                                backgroundColor: c.raised,
                                labelStyle: TextStyle(
                                  color: isAll ? c.onAccent : c.textSecondary,
                                  fontSize: YahkFont.label,
                                  fontWeight: isAll
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                                side: BorderSide(color: c.inkAt(0.08)),
                              );
                            }
                            final cat = _categories[index - 1];
                            final isActive = _activeCategory == cat.slug;
                            return FilterChip(
                              label: Text(cat.name),
                              selected: isActive,
                              onSelected: (selected) =>
                                  _filterByCategory(selected ? cat : null),
                              selectedColor: c.accentFill,
                              backgroundColor: c.raised,
                              labelStyle: TextStyle(
                                color: isActive ? c.onAccent : c.textSecondary,
                                fontSize: YahkFont.label,
                                fontWeight: isActive
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                              side: BorderSide(color: c.inkAt(0.08)),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: YahkSpacing.x4),
                    ],
                  ],
                ),
              ),
            ),
            if (_loading)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x8),
                  child: Center(
                    child: CircularProgressIndicator(color: c.accent),
                  ),
                ),
              )
            else if (_displayedRecipes.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x8),
                  child: Center(
                    child: Text(
                      _searchController.text.isNotEmpty
                          ? 'No matching recipes found'
                          : 'No recipes in Mealie yet',
                      style: TextStyle(
                        color: c.textMuted,
                        fontSize: YahkFont.body,
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  YahkSpacing.x5,
                  0,
                  YahkSpacing.x5,
                  YahkSpacing.x6,
                ),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: YahkSpacing.x3,
                    mainAxisSpacing: YahkSpacing.x3,
                    childAspectRatio: 0.92,
                  ),
                  itemCount: _displayedRecipes.length,
                  itemBuilder: (context, index) => _buildRecipeCard(
                    _displayedRecipes[index],
                    service,
                    token,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildTodayMenuCard(
    MealieMealPlanEntry entry,
    MealieService service,
    String token,
  ) {
    final c = context.yahkColors;
    final recipe = entry.recipe;
    return GestureDetector(
      onTap: recipe != null ? () => _selectRecipe(recipe.slug) : null,
      child: Container(
        width: 240,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.raised,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.inkAt(0.1)),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (recipe != null)
              CachedNetworkImage(
                imageUrl: service.imageUrl(recipe.id),
                httpHeaders: {'Authorization': 'Bearer $token'},
                memCacheWidth: 420,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => Container(
                  color: c.raised,
                  child: Icon(Icons.restaurant,
                      color: c.textMuted, size: YahkIcon.lg),
                ),
              )
            else
              Container(
                color: c.raised,
                child: Icon(iconForMealSlot(entry.slot),
                    color: c.inkAt(0.15), size: 52),
              ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x22000000), // theme-exempt: photo overlay
                    Color(0xCC000000), // theme-exempt: photo overlay
                  ],
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(iconForMealSlot(entry.slot),
                        size: 12, color: c.onAccent),
                    const SizedBox(width: 4),
                    Text(
                      entry.slotLabel.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: c.onAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.displayName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white, // theme-exempt: photo overlay
                      height: 1.2,
                    ),
                  ),
                  if (recipe?.totalTime != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      _formatMinutes(recipe!.totalTime!),
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xCCFFFFFF), // theme-exempt: photo overlay
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecipeCard(
    MealieRecipeSummary recipe,
    MealieService service,
    String token,
  ) {
    final c = context.yahkColors;
    return GestureDetector(
      onTap: () => _selectRecipe(recipe.slug),
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.raised,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.inkAt(0.08)),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CachedNetworkImage(
              imageUrl: service.imageUrl(recipe.id),
              httpHeaders: {'Authorization': 'Bearer $token'},
              memCacheWidth: 420,
              fit: BoxFit.cover,
              placeholder: (_, _) => Container(color: c.raised),
              errorWidget: (_, _, _) => Container(
                color: c.raised,
                child: Icon(Icons.restaurant,
                    color: c.inkAt(0.18), size: 42),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.45, 1.0],
                  colors: [
                    Color(0x44000000), // theme-exempt: photo overlay
                    Color(0x11000000), // theme-exempt: photo overlay
                    Color(0xE6000000), // theme-exempt: photo overlay
                  ],
                ),
              ),
            ),
            // Quick "+ Plan" pill in top-right
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: const Color(0xCC09090B), // theme-exempt: photo overlay
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  onTap: () => _assignRecipeToMealPlan(
                    recipeId: recipe.id,
                    recipeName: recipe.name,
                  ),
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.55),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add, size: 13, color: c.accentText),
                        const SizedBox(width: 3),
                        Text(
                          'Plan',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: c.accentText,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Bottom title + time/rating chips
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    recipe.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white, // theme-exempt: photo overlay
                      height: 1.2,
                    ),
                  ),
                  if (recipe.totalTime != null ||
                      (recipe.rating != null && recipe.rating! > 0)) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (recipe.totalTime != null) ...[
                          const Icon(Icons.schedule,
                              size: 12,
                              color: Color(0xCCFFFFFF)), // theme-exempt: photo overlay
                          const SizedBox(width: 4),
                          Text(
                            _formatMinutes(recipe.totalTime!),
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xCCFFFFFF), // theme-exempt: photo overlay
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        if (recipe.rating != null && recipe.rating! > 0) ...[
                          Icon(Icons.star, size: 13, color: c.warning),
                          const SizedBox(width: 2),
                          Text(
                            '${recipe.rating}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: c.warning,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 7-Day Meal Plan tab
  // ---------------------------------------------------------------------------

  Widget _buildMealPlanTab(MealieService service) {
    final c = context.yahkColors;
    final token = ref.read(hubConfigProvider).mealieToken;
    final days = List<DateTime>.generate(
      7,
      (i) => _today.add(Duration(days: i)),
    );
    final selectedEntries = _entriesForDay(_selectedPlanDay);

    return Column(
      children: [
        // 7-day strip
        SizedBox(
          height: 76,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(
              horizontal: YahkSpacing.x5,
              vertical: YahkSpacing.x1,
            ),
            scrollDirection: Axis.horizontal,
            itemCount: days.length,
            separatorBuilder: (_, _) => const SizedBox(width: YahkSpacing.x2),
            itemBuilder: (context, i) {
              final day = days[i];
              final selected =
                  formatMealieDate(day) == formatMealieDate(_selectedPlanDay);
              final count = _entriesForDay(day).length;
              return InkWell(
                onTap: () => setState(() => _selectedPlanDay = day),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: 84,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: selected ? c.accentFill : c.raised,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: selected ? c.accent : c.inkAt(0.1),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        i == 0
                            ? 'Today'
                            : (i == 1 ? 'Tmrw' : _weekdays[day.weekday - 1]),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: selected ? c.onAccent : c.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_months[day.month - 1]} ${day.day}',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: selected ? c.onAccent : c.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: count > 0
                              ? (selected ? c.onAccent : c.accent)
                              : Colors.transparent,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        // Selected day's meal slots
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              YahkSpacing.x5,
              YahkSpacing.x3,
              YahkSpacing.x5,
              YahkSpacing.x6,
            ),
            children: [
              Text(
                _friendlyDayLabel(_selectedPlanDay),
                style: TextStyle(
                  fontSize: YahkFont.title,
                  fontWeight: FontWeight.w600,
                  color: c.text,
                ),
              ),
              const SizedBox(height: YahkSpacing.x3),
              for (final slot in MealSlot.values) ...[
                _buildMealSlotSection(
                  slot: slot,
                  entries:
                      selectedEntries.where((e) => e.slot == slot).toList(),
                  service: service,
                  token: token,
                  c: c,
                ),
                const SizedBox(height: YahkSpacing.x3),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMealSlotSection({
    required MealSlot slot,
    required List<MealieMealPlanEntry> entries,
    required MealieService service,
    required String token,
    required YahkColors c,
  }) {
    return Container(
      padding: const EdgeInsets.all(YahkSpacing.x4),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.inkAt(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(iconForMealSlot(slot), size: 18, color: c.accentText),
              const SizedBox(width: YahkSpacing.x2),
              Text(
                slot.label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _surpriseMe(_selectedPlanDay, slot),
                icon: Icon(Icons.casino_outlined,
                    size: 16, color: c.textSecondary),
                label: Text(
                  'Surprise me',
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
              ),
            ],
          ),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Nothing planned yet',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: c.textMuted,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _activeTab = _MealieTab.recipes),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Browse recipes'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.accentText,
                      side: BorderSide(color: c.accent.withValues(alpha: 0.4)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final entry in entries) ...[
              const SizedBox(height: YahkSpacing.x2),
              InkWell(
                onTap: entry.recipe != null
                    ? () => _selectRecipe(entry.recipe!.slug)
                    : null,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(YahkSpacing.x2),
                  decoration: BoxDecoration(
                    color: c.inkAt(0.04),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: entry.recipe != null
                              ? CachedNetworkImage(
                                  imageUrl: service.imageUrl(entry.recipe!.id),
                                  httpHeaders: {
                                    'Authorization': 'Bearer $token'
                                  },
                                  memCacheWidth: 120,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, _, _) => Container(
                                    color: c.inkAt(0.08),
                                    child: Icon(Icons.restaurant,
                                        color: c.textMuted, size: 22),
                                  ),
                                )
                              : Container(
                                  color: c.inkAt(0.08),
                                  child: Icon(iconForMealSlot(slot),
                                      color: c.textMuted, size: 22),
                                ),
                        ),
                      ),
                      const SizedBox(width: YahkSpacing.x3),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: c.text,
                              ),
                            ),
                            if (entry.recipe?.totalTime != null)
                              Text(
                                _formatMinutes(entry.recipe!.totalTime!),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: c.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (entry.id != null)
                        IconButton(
                          onPressed: () => _removePlanEntry(entry),
                          icon: Icon(Icons.delete_outline,
                              color: c.textMuted, size: 20),
                          tooltip: 'Remove',
                        ),
                    ],
                  ),
                ),
              ),
            ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Recipe detail view
  // ---------------------------------------------------------------------------

  Widget _buildRecipeDetail(MealieService service) {
    final recipe = _selectedRecipe!;
    final c = context.yahkColors;
    final token = ref.read(hubConfigProvider).mealieToken;

    return SafeArea(
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 780;
          return ListView(
            padding: const EdgeInsets.only(bottom: YahkSpacing.x8),
            children: [
              // Hero image banner
              SizedBox(
                height: 220,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CachedNetworkImage(
                      imageUrl: service.imageUrl(recipe.id),
                      httpHeaders: {'Authorization': 'Bearer $token'},
                      memCacheWidth: 900,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Container(
                        color: c.raised,
                        child: Icon(Icons.restaurant,
                            color: c.inkAt(0.18), size: 64),
                      ),
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x77000000), // theme-exempt: photo overlay
                            Color(0x22000000), // theme-exempt: photo overlay
                            Color(0xEE000000), // theme-exempt: photo overlay
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      top: 12,
                      left: 12,
                      child: Material(
                        color: const Color(0xAA09090B), // theme-exempt: photo overlay
                        shape: const CircleBorder(),
                        child: IconButton(
                          icon: const Icon(Icons.arrow_back,
                              color: Colors.white), // theme-exempt: photo overlay
                          onPressed: () =>
                              setState(() => _selectedRecipe = null),
                          tooltip: 'Back to recipes',
                        ),
                      ),
                    ),
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: 16,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            recipe.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: Colors.white, // theme-exempt: photo overlay
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: YahkSpacing.x2,
                            runSpacing: YahkSpacing.x1,
                            children: [
                              if (recipe.prepTime != null)
                                _heroBadge('Prep ${_formatMinutes(recipe.prepTime!)}'),
                              if (recipe.cookTime != null)
                                _heroBadge('Cook ${_formatMinutes(recipe.cookTime!)}'),
                              if (recipe.totalTime != null)
                                _heroBadge('Total ${_formatMinutes(recipe.totalTime!)}'),
                              if (recipe.recipeYield != null &&
                                  recipe.recipeYield!.isNotEmpty)
                                _heroBadge(recipe.recipeYield!),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Action bar
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  YahkSpacing.x5,
                  YahkSpacing.x4,
                  YahkSpacing.x5,
                  YahkSpacing.x4,
                ),
                child: Wrap(
                  spacing: YahkSpacing.x3,
                  runSpacing: YahkSpacing.x2,
                  children: [
                    if (recipe.instructions.isNotEmpty)
                      ElevatedButton.icon(
                        onPressed: () => _openCookMode(recipe),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: const Text(
                          'Start Cook Mode',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: c.onAccent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () => _assignRecipeToMealPlan(
                        recipeId: recipe.id,
                        recipeName: recipe.name,
                      ),
                      icon: Icon(Icons.calendar_today,
                          size: 16, color: c.accentText),
                      label: Text(
                        'Plan Meal',
                        style: TextStyle(
                          color: c.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        side: BorderSide(color: c.inkAt(0.2)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _addingToList
                          ? null
                          : () => _addRecipeToShoppingList(recipe),
                      icon: Icon(Icons.add_shopping_cart,
                          size: 16, color: c.accentText),
                      label: Text(
                        _addingToList ? 'Adding…' : 'Add to Shopping List',
                        style: TextStyle(
                          color: c.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        side: BorderSide(color: c.inkAt(0.2)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (recipe.description != null &&
                  recipe.description!.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    YahkSpacing.x5,
                    0,
                    YahkSpacing.x5,
                    YahkSpacing.x4,
                  ),
                  child: Text(
                    recipe.description!.trim(),
                    style: TextStyle(
                      fontSize: 14.5,
                      color: c.textSecondary,
                      height: 1.45,
                    ),
                  ),
                ),

              // Ingredients + Instructions
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: YahkSpacing.x5),
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 2,
                            child: _buildIngredientsCard(recipe, c),
                          ),
                          const SizedBox(width: YahkSpacing.x4),
                          Expanded(
                            flex: 3,
                            child: _buildInstructionsCard(recipe, c),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          _buildIngredientsCard(recipe, c),
                          const SizedBox(height: YahkSpacing.x4),
                          _buildInstructionsCard(recipe, c),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _heroBadge(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0x9909090B), // theme-exempt: photo overlay
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: Colors.white24), // theme-exempt: photo overlay
        ),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            color: Colors.white, // theme-exempt: photo overlay
            fontWeight: FontWeight.w500,
          ),
        ),
      );

  Widget _buildIngredientsCard(MealieRecipe recipe, YahkColors c) {
    return Container(
      padding: const EdgeInsets.all(YahkSpacing.x4),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.inkAt(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Ingredients',
            style: TextStyle(
              fontSize: YahkFont.title,
              fontWeight: FontWeight.w600,
              color: c.text,
            ),
          ),
          const SizedBox(height: YahkSpacing.x3),
          for (var i = 0; i < recipe.ingredients.length; i++)
            InkWell(
              onTap: () => setState(() {
                if (!_checkedIngredients.remove(i)) {
                  _checkedIngredients.add(i);
                }
              }),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      _checkedIngredients.contains(i)
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 19,
                      color: _checkedIngredients.contains(i)
                          ? c.accentText
                          : c.textMuted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        recipe.ingredients[i].display,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.35,
                          color: _checkedIngredients.contains(i)
                              ? c.textMuted
                              : c.text,
                          decoration: _checkedIngredients.contains(i)
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInstructionsCard(MealieRecipe recipe, YahkColors c) {
    return Container(
      padding: const EdgeInsets.all(YahkSpacing.x4),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.inkAt(0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Instructions',
            style: TextStyle(
              fontSize: YahkFont.title,
              fontWeight: FontWeight.w600,
              color: c.text,
            ),
          ),
          const SizedBox(height: YahkSpacing.x3),
          for (var i = 0; i < recipe.instructions.length; i++) ...[
            if (i > 0) const SizedBox(height: YahkSpacing.x4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.accentFill,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.onAccent,
                    ),
                  ),
                ),
                const SizedBox(width: YahkSpacing.x3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.instructions[i].text,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.5,
                          color: c.text,
                        ),
                      ),
                      Builder(builder: (_) {
                        final durs =
                            extractStepDurations(recipe.instructions[i].text);
                        if (durs.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              for (final d in durs)
                                ActionChip(
                                  avatar: Icon(Icons.timer_outlined,
                                      size: 14, color: c.accentText),
                                  label: Text(d.label),
                                  onPressed: () => _openCookMode(recipe),
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor:
                                      c.accent.withValues(alpha: 0.12),
                                  side: BorderSide(
                                    color: c.accent.withValues(alpha: 0.35),
                                  ),
                                  labelStyle: TextStyle(
                                    fontSize: 11.5,
                                    color: c.accentText,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _formatMinutes(int minutes) {
    if (minutes < 60) return '$minutes min';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }
}
