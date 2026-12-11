import 'package:flutter/material.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import 'models.dart';

/// Shows a kiosk-friendly dialog to assign a recipe to a day and meal slot
/// (`Breakfast`, `Brunch`, `Lunch`, `Dinner`, `Snack`).
Future<({DateTime date, MealSlot slot})?> showAssignMealDialog(
  BuildContext context, {
  required String recipeName,
  DateTime? initialDate,
  MealSlot initialSlot = MealSlot.dinner,
}) {
  return showDialog<({DateTime date, MealSlot slot})>(
    context: context,
    builder: (_) => _AssignMealDialog(
      recipeName: recipeName,
      initialDate: initialDate,
      initialSlot: initialSlot,
    ),
  );
}

IconData iconForMealSlot(MealSlot slot) {
  switch (slot) {
    case MealSlot.breakfast:
      return Icons.wb_twilight;
    case MealSlot.brunch:
      return Icons.brunch_dining;
    case MealSlot.lunch:
      return Icons.lunch_dining;
    case MealSlot.dinner:
      return Icons.dinner_dining;
    case MealSlot.snack:
      return Icons.cookie_outlined;
  }
}

class _AssignMealDialog extends StatefulWidget {
  final String recipeName;
  final DateTime? initialDate;
  final MealSlot initialSlot;

  const _AssignMealDialog({
    required this.recipeName,
    this.initialDate,
    required this.initialSlot,
  });

  @override
  State<_AssignMealDialog> createState() => _AssignMealDialogState();
}

class _AssignMealDialogState extends State<_AssignMealDialog> {
  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  late final DateTime _today;
  late DateTime _selectedDate;
  late MealSlot _selectedSlot;
  int _weekOffset = 0; // 0 = this week (0..6), 1 = next week (7..13)

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _today = DateTime(now.year, now.month, now.day);
    final init = widget.initialDate ?? _today;
    _selectedDate = DateTime(init.year, init.month, init.day);
    if (_selectedDate.difference(_today).inDays >= 7) {
      _weekOffset = 1;
    }
    _selectedSlot = widget.initialSlot;
  }

  String _dayShortLabel(DateTime d) {
    final diff = d.difference(_today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tmrw';
    return _weekdays[d.weekday - 1];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final days = List<DateTime>.generate(
      7,
      (i) => _today.add(Duration(days: _weekOffset * 7 + i)),
    );

    return Dialog(
      backgroundColor: c.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: c.inkAt(0.12)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(YahkSpacing.x6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.calendar_today, size: 20, color: c.accentText),
                  const SizedBox(width: YahkSpacing.x2),
                  Expanded(
                    child: Text(
                      'Plan Meal',
                      style: TextStyle(
                        fontSize: YahkFont.title,
                        fontWeight: FontWeight.w600,
                        color: c.text,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, color: c.textMuted),
                    tooltip: 'Close',
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x1),
              Text(
                widget.recipeName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: YahkFont.body,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: YahkSpacing.x5),

              // Day picker header + week switch
              Row(
                children: [
                  Text(
                    'DAY',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: c.textMuted,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setState(() {
                      _weekOffset = _weekOffset == 0 ? 1 : 0;
                    }),
                    child: Text(
                      _weekOffset == 0 ? 'Next week →' : '← This week',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: c.accentText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x2),
              Wrap(
                spacing: YahkSpacing.x2,
                runSpacing: YahkSpacing.x2,
                children: [
                  for (final day in days) _buildDayPill(day, c),
                ],
              ),

              const SizedBox(height: YahkSpacing.x5),
              Text(
                'MEAL',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: c.textMuted,
                ),
              ),
              const SizedBox(height: YahkSpacing.x2),
              Wrap(
                spacing: YahkSpacing.x2,
                runSpacing: YahkSpacing.x2,
                children: [
                  for (final slot in MealSlot.values) _buildSlotChip(slot, c),
                ],
              ),

              const SizedBox(height: YahkSpacing.x6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text('Cancel', style: TextStyle(color: c.textMuted)),
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).pop(
                      (date: _selectedDate, slot: _selectedSlot),
                    ),
                    icon: const Icon(Icons.check, size: 18),
                    label: Text(
                      'Assign ${_selectedSlot.label}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: c.accent,
                      foregroundColor: c.onAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: YahkSpacing.x5,
                        vertical: YahkSpacing.x3,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDayPill(DateTime day, YahkColors c) {
    final selected = formatMealieDate(day) == formatMealieDate(_selectedDate);
    return InkWell(
      onTap: () => setState(() => _selectedDate = day),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 64,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? c.accentFill : c.inkAt(0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? c.accent : c.inkAt(0.1),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _dayShortLabel(day),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: selected ? c.onAccent : c.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${_months[day.month - 1]} ${day.day}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? c.onAccent : c.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSlotChip(MealSlot slot, YahkColors c) {
    final selected = slot == _selectedSlot;
    return InkWell(
      onTap: () => setState(() => _selectedSlot = slot),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? c.accentFill : c.inkAt(0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? c.accent : c.inkAt(0.1),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              iconForMealSlot(slot),
              size: 16,
              color: selected ? c.onAccent : c.textSecondary,
            ),
            const SizedBox(width: 6),
            Text(
              slot.label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.onAccent : c.text,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
