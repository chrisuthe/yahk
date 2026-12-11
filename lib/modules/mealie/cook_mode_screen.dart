import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import 'models.dart';

/// Full-screen hands-friendly step-by-step cooking mode for a [MealieRecipe],
/// with tappable kitchen timers extracted from instruction steps and a quick
/// ingredients overlay.
class MealieCookModeScreen extends StatefulWidget {
  final MealieRecipe recipe;
  final Set<int> initialCheckedIngredients;

  const MealieCookModeScreen({
    super.key,
    required this.recipe,
    this.initialCheckedIngredients = const {},
  });

  @override
  State<MealieCookModeScreen> createState() => _MealieCookModeScreenState();
}

class _MealieCookModeScreenState extends State<MealieCookModeScreen> {
  int _stepIndex = 0;
  bool _showIngredients = false;
  late final Set<int> _checked;

  // Built-in kitchen countdown timer
  Timer? _ticker;
  String? _timerLabel;
  int _remainingSeconds = 0;
  bool _timerRunning = false;
  bool _timerFinished = false;

  @override
  void initState() {
    super.initState();
    _checked = {...widget.initialCheckedIngredients};
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _startTimer(RecipeStepDuration d) {
    _ticker?.cancel();
    setState(() {
      _timerLabel = d.label;
      _remainingSeconds = d.duration.inSeconds;
      _timerRunning = true;
      _timerFinished = false;
    });
    _resumeTicker();
  }

  void _resumeTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_remainingSeconds <= 1) {
        _ticker?.cancel();
        setState(() {
          _remainingSeconds = 0;
          _timerRunning = false;
          _timerFinished = true;
        });
      } else {
        setState(() => _remainingSeconds--);
      }
    });
  }

  void _toggleTimerPause() {
    if (_timerFinished) {
      _clearTimer();
      return;
    }
    if (_timerRunning) {
      _ticker?.cancel();
      setState(() => _timerRunning = false);
    } else if (_remainingSeconds > 0) {
      setState(() => _timerRunning = true);
      _resumeTicker();
    }
  }

  void _clearTimer() {
    _ticker?.cancel();
    setState(() {
      _timerLabel = null;
      _remainingSeconds = 0;
      _timerRunning = false;
      _timerFinished = false;
    });
  }

  String _formatRemaining(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final steps = widget.recipe.instructions;
    final hasSteps = steps.isNotEmpty;
    final step = hasSteps ? steps[_stepIndex] : null;
    final durations =
        step != null ? extractStepDurations(step.text) : const <RecipeStepDuration>[];

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Column(
          children: [
            // Top bar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                YahkSpacing.x4,
                YahkSpacing.x3,
                YahkSpacing.x4,
                YahkSpacing.x2,
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(_checked),
                    icon: Icon(Icons.close, color: c.text),
                    tooltip: 'Exit Cook Mode',
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.recipe.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: YahkFont.bodyLg,
                            fontWeight: FontWeight.w600,
                            color: c.text,
                          ),
                        ),
                        if (hasSteps)
                          Text(
                            'Step ${_stepIndex + 1} of ${steps.length}',
                            style: TextStyle(
                              fontSize: YahkFont.label,
                              color: c.accentText,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_timerLabel != null) ...[
                    _buildActiveTimerPill(c),
                    const SizedBox(width: YahkSpacing.x2),
                  ],
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _showIngredients = !_showIngredients),
                    icon: Icon(
                      _showIngredients ? Icons.menu_book : Icons.checklist,
                      size: 18,
                    ),
                    label: Text(_showIngredients ? 'Steps' : 'Ingredients'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.text,
                      side: BorderSide(color: c.inkAt(0.18)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Progress bar
            if (hasSteps)
              LinearProgressIndicator(
                value: (_stepIndex + 1) / steps.length,
                minHeight: 3,
                color: c.accent,
                backgroundColor: c.inkAt(0.08),
              ),

            // Main content
            Expanded(
              child: _showIngredients
                  ? _buildIngredientsList(c)
                  : _buildStepView(c, step, durations),
            ),

            // Bottom navigation
            if (!_showIngredients && hasSteps)
              Padding(
                padding: const EdgeInsets.all(YahkSpacing.x4),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _stepIndex > 0
                            ? () => setState(() => _stepIndex--)
                            : null,
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Previous'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          foregroundColor: c.text,
                          side: BorderSide(color: c.inkAt(0.18)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: YahkSpacing.x3),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: _stepIndex < steps.length - 1
                            ? () => setState(() => _stepIndex++)
                            : () => Navigator.of(context).pop(_checked),
                        icon: Icon(
                          _stepIndex < steps.length - 1
                              ? Icons.arrow_forward
                              : Icons.check_circle_outline,
                        ),
                        label: Text(
                          _stepIndex < steps.length - 1
                              ? 'Next Step'
                              : 'Done Cooking',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: c.onAccent,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveTimerPill(YahkColors c) {
    final color = _timerFinished ? const Color(0xFF4ADE80) : c.accent;
    return InkWell(
      onTap: _toggleTimerPause,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _timerFinished
                  ? Icons.notifications_active
                  : (_timerRunning ? Icons.timer : Icons.pause),
              size: 16,
              color: color,
            ),
            const SizedBox(width: 6),
            Text(
              _timerFinished ? 'Timer done!' : _formatRemaining(_remainingSeconds),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _clearTimer,
              child: Icon(Icons.close, size: 15, color: color),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepView(
    YahkColors c,
    MealieInstruction? step,
    List<RecipeStepDuration> durations,
  ) {
    if (step == null) {
      return Center(
        child: Text(
          'No step-by-step instructions for this recipe.',
          style: TextStyle(fontSize: YahkFont.bodyLg, color: c.textMuted),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: YahkSpacing.x8,
          vertical: YahkSpacing.x6,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                step.text,
                style: TextStyle(
                  fontSize: 24,
                  height: 1.55,
                  fontWeight: FontWeight.w400,
                  color: c.text,
                ),
              ),
              if (durations.isNotEmpty) ...[
                const SizedBox(height: YahkSpacing.x6),
                Wrap(
                  spacing: YahkSpacing.x2,
                  runSpacing: YahkSpacing.x2,
                  children: [
                    for (final d in durations)
                      ActionChip(
                        avatar: Icon(Icons.timer_outlined,
                            size: 18, color: c.accentText),
                        label: Text('Start ${d.label} timer'),
                        onPressed: () => _startTimer(d),
                        backgroundColor: c.accent.withValues(alpha: 0.14),
                        side: BorderSide(color: c.accent.withValues(alpha: 0.35)),
                        labelStyle: TextStyle(
                          color: c.accentText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIngredientsList(YahkColors c) {
    final ingredients = widget.recipe.ingredients;
    if (ingredients.isEmpty) {
      return Center(
        child: Text(
          'No ingredients listed.',
          style: TextStyle(fontSize: YahkFont.bodyLg, color: c.textMuted),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(YahkSpacing.x5),
      itemCount: ingredients.length,
      itemBuilder: (context, i) {
        final ing = ingredients[i];
        final done = _checked.contains(i);
        return InkWell(
          onTap: () => setState(() {
            if (done) {
              _checked.remove(i);
            } else {
              _checked.add(i);
            }
          }),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            child: Row(
              children: [
                Icon(
                  done ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: done ? c.accentText : c.textMuted,
                  size: 22,
                ),
                const SizedBox(width: YahkSpacing.x3),
                Expanded(
                  child: Text(
                    ing.display,
                    style: TextStyle(
                      fontSize: 17,
                      color: done ? c.textMuted : c.text,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
