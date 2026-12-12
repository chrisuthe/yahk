import 'package:flutter/material.dart';

import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../services/home_assistant_service.dart';
import '../../utils/time_format.dart';
import 'calendar_actions.dart';
import 'models.dart';

/// Opens the touch-friendly "New event" modal sheet for writable Home Assistant
/// calendars, with an optional one-tap handoff to the kiosk's Voice Assistant.
///
/// Returns `true` if an event was created, `false`/`null` otherwise.
Future<bool?> showCalendarEventEditorSheet({
  required BuildContext context,
  required HomeAssistantService ha,
  required List<CalendarSource> writableSources,
  required bool use24h,
  DateTime? initialDate,
  TimeOfDay? initialTime,
  String? initialSourceId,
  CalendarEvent? editingEvent,
  String? voiceSatelliteId,
  VoidCallback? onVoiceStarted,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: CalendarColors.of(context).sheet,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxWidth: CalendarSizes.sheetMaxWidth,
      maxHeight: MediaQuery.sizeOf(context).height * 0.9,
    ),
    shape: RoundedRectangleBorder(
      side: BorderSide(color: CalendarColors.of(context).sheetBorder),
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(CalendarRadii.sheet),
      ),
    ),
    builder: (sheetContext) => DefaultTextStyle.merge(
      style: CalendarType.of(sheetContext),
      child: CalendarEventEditorSheet(
        ha: ha,
        writableSources: writableSources,
        use24h: use24h,
        initialDate: initialDate,
        initialTime: initialTime,
        initialSourceId: initialSourceId,
        editingEvent: editingEvent,
        voiceSatelliteId: voiceSatelliteId,
        onVoiceStarted: onVoiceStarted,
      ),
    ),
  );
}

class CalendarEventEditorSheet extends StatefulWidget {
  const CalendarEventEditorSheet({
    super.key,
    required this.ha,
    required this.writableSources,
    required this.use24h,
    this.initialDate,
    this.initialTime,
    this.initialSourceId,
    this.editingEvent,
    this.voiceSatelliteId,
    this.onVoiceStarted,
  });

  final HomeAssistantService ha;
  final List<CalendarSource> writableSources;
  final bool use24h;
  final DateTime? initialDate;
  final TimeOfDay? initialTime;
  final String? initialSourceId;
  final CalendarEvent? editingEvent;
  final String? voiceSatelliteId;
  final VoidCallback? onVoiceStarted;

  @override
  State<CalendarEventEditorSheet> createState() =>
      _CalendarEventEditorSheetState();
}

class _CalendarEventEditorSheetState extends State<CalendarEventEditorSheet> {
  static const _durationPresets = <({String label, int minutes})>[
    (label: '30m', minutes: 30),
    (label: '1h', minutes: 60),
    (label: '1.5h', minutes: 90),
    (label: '2h', minutes: 120),
    (label: '3h', minutes: 180),
  ];

  final _titleController = TextEditingController();
  final _locationController = TextEditingController();
  final _notesController = TextEditingController();

  late CalendarSource _selectedSource;
  late DateTime _startDate;
  late DateTime _endDate;
  late TimeOfDay _startTime;
  late TimeOfDay _endTime;
  bool _allDay = false;
  CalendarRecurrence _recurrence = CalendarRecurrence.none;
  bool _applyToFuture = false;
  bool _saving = false;
  bool _startingVoice = false;
  String? _error;

  bool get _isEditing => widget.editingEvent != null;
  bool get _isRecurringInstance {
    final recId = widget.editingEvent?.recurrenceId;
    return recId != null && recId.isNotEmpty;
  }

  @override
  void initState() {
    super.initState();
    final editing = widget.editingEvent;
    final targetSourceId = editing?.sourceId ?? widget.initialSourceId;
    _selectedSource = widget.writableSources
            .where((s) => s.id == targetSourceId)
            .firstOrNull ??
        widget.writableSources.first;

    if (editing != null) {
      _titleController.text = editing.summary;
      _locationController.text = editing.location ?? '';
      _notesController.text = editing.description ?? '';
      _allDay = editing.allDay;
      if (editing.allDay) {
        final s = DateTime(
          editing.start.year,
          editing.start.month,
          editing.start.day,
        );
        // Exclusive HA end -> inclusive UI end date.
        final exclusiveEnd = DateTime(
          editing.end.year,
          editing.end.month,
          editing.end.day,
        );
        final inclusiveEnd =
            DateTime(exclusiveEnd.year, exclusiveEnd.month, exclusiveEnd.day - 1);
        _startDate = s;
        _endDate = inclusiveEnd.isBefore(s) ? s : inclusiveEnd;
        _startTime = const TimeOfDay(hour: 9, minute: 0);
        _endTime = const TimeOfDay(hour: 10, minute: 0);
      } else {
        final localStart = editing.start.toLocal();
        final localEnd = editing.end.toLocal();
        _startDate = DateTime(localStart.year, localStart.month, localStart.day);
        _endDate = DateTime(localEnd.year, localEnd.month, localEnd.day);
        _startTime = TimeOfDay(hour: localStart.hour, minute: localStart.minute);
        _endTime = TimeOfDay(hour: localEnd.hour, minute: localEnd.minute);
      }
      return;
    }

    final now = DateTime.now();
    final d = widget.initialDate ?? DateTime(now.year, now.month, now.day);
    _startDate = DateTime(d.year, d.month, d.day);
    _endDate = _startDate;
    final defaultHour = (now.hour + 1) % 24;
    _startTime = widget.initialTime ?? TimeOfDay(hour: defaultHour, minute: 0);
    _endTime = _addMinutes(_startTime, 60);
  }

  @override
  void dispose() {
    _titleController.dispose();
    _locationController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  static TimeOfDay _addMinutes(TimeOfDay t, int minutes) {
    final total = (t.hour * 60 + t.minute + minutes) % (24 * 60);
    return TimeOfDay(hour: total ~/ 60, minute: total % 60);
  }

  int get _durationMinutes {
    final startMin = _startTime.hour * 60 + _startTime.minute;
    final endMin = _endTime.hour * 60 + _endTime.minute;
    final diff = endMin - startMin;
    return diff > 0 ? diff : diff + 24 * 60;
  }

  DateTime _combine(DateTime date, TimeOfDay time) =>
      DateTime(date.year, date.month, date.day, time.hour, time.minute);

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final span = _endDate.difference(_startDate).inDays;
      _startDate = DateTime(picked.year, picked.month, picked.day);
      _endDate = _startDate.add(Duration(days: span < 0 ? 0 : span));
    });
  }

  Future<void> _pickEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate.isBefore(_startDate) ? _startDate : _endDate,
      firstDate: _startDate,
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _endDate = DateTime(picked.year, picked.month, picked.day);
    });
  }

  Future<void> _pickStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
    );
    if (picked == null || !mounted) return;
    setState(() {
      final prevDuration = _durationMinutes;
      _startTime = picked;
      _endTime = _addMinutes(picked, prevDuration);
    });
  }

  Future<void> _pickEndTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _endTime,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _endTime = picked;
    });
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Enter a title for this event.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });

    final DateTime start;
    final DateTime end;
    if (_allDay) {
      start = _startDate;
      // Convert inclusive UI end date to exclusive HA end_date.
      final inclusiveEnd = _endDate.isBefore(_startDate) ? _startDate : _endDate;
      end = DateTime(inclusiveEnd.year, inclusiveEnd.month, inclusiveEnd.day + 1);
    } else {
      start = _combine(_startDate, _startTime);
      var candidateEnd = _combine(_startDate, _endTime);
      if (!candidateEnd.isAfter(start)) {
        candidateEnd = candidateEnd.add(const Duration(days: 1));
      }
      end = candidateEnd;
    }

    final editing = widget.editingEvent;
    final reply = editing != null
        ? await updateHaCalendarEvent(
            ha: widget.ha,
            entityId: _selectedSource.entityId,
            uid: editing.uid,
            summary: title,
            start: start,
            end: end,
            allDay: _allDay,
            location: _locationController.text,
            description: _notesController.text,
            recurrenceId: editing.recurrenceId,
            recurrenceRange:
                (_isRecurringInstance && _applyToFuture) ? 'THISANDFUTURE' : null,
            rrule: (!_isRecurringInstance || _applyToFuture)
                ? _recurrence.rrule
                : null,
          )
        : await createHaCalendarEvent(
            ha: widget.ha,
            entityId: _selectedSource.entityId,
            summary: title,
            start: start,
            end: end,
            allDay: _allDay,
            location: _locationController.text,
            description: _notesController.text,
            rrule: _recurrence.rrule,
          );

    if (!mounted) return;
    if (reply.success) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = reply.errorMessage ??
            (_isEditing
                ? 'Could not update event in Home Assistant.'
                : 'Could not add event to Home Assistant.');
      });
    }
  }

  Future<void> _startVoice() async {
    final satelliteId = widget.voiceSatelliteId;
    if (satelliteId == null || _startingVoice) return;
    setState(() {
      _startingVoice = true;
      _error = null;
    });

    final reply = await startVoiceCalendarAdd(
      ha: widget.ha,
      satelliteEntityId: satelliteId,
      writableSources: widget.writableSources,
      prefillDate: _startDate,
      prefillTime: _allDay ? null : _startTime,
      preferredSource: _selectedSource,
      use24h: widget.use24h,
    );

    if (!mounted) return;
    if (reply.success) {
      widget.onVoiceStarted?.call();
      Navigator.of(context).pop(false);
    } else {
      setState(() {
        _startingVoice = false;
        _error = reply.errorMessage ?? 'Could not start voice assistant.';
      });
    }
  }

  InputDecoration _fieldDecoration(
    CalendarColors colors,
    String hint, {
    IconData? icon,
  }) =>
      InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: colors.textDim),
        prefixIcon: icon == null
            ? null
            : Icon(icon, size: YahkIcon.md, color: colors.sheetIcon),
        filled: true,
        fillColor: colors.control,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: YahkSpacing.x4,
          vertical: YahkSpacing.x3,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CalendarRadii.card),
          borderSide: BorderSide(color: colors.sheetBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CalendarRadii.card),
          borderSide: BorderSide(color: colors.sheetBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(CalendarRadii.card),
          borderSide: BorderSide(color: colors.accent, width: 1.5),
        ),
      );

  Widget _pickerPill({
    required CalendarColors colors,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) =>
      Material(
        color: colors.control,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CalendarRadii.card),
          side: BorderSide(color: colors.sheetBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _saving ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: YahkSpacing.x4,
              vertical: YahkSpacing.x3,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: YahkIcon.sm, color: colors.sheetIcon),
                const SizedBox(width: YahkSpacing.x2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: CalendarType.sheetBody,
                    fontWeight: FontWeight.w500,
                    color: colors.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final startTimeStr = formatTime(
      _combine(_startDate, _startTime),
      widget.use24h,
    );
    final endTimeStr = formatTime(
      _combine(_startDate, _endTime),
      widget.use24h,
    );

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          YahkSpacing.x6,
          0,
          YahkSpacing.x6,
          YahkSpacing.x6 + bottomInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header row: title + optional voice handoff + close
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEditing ? 'Edit event' : 'New event',
                    style: TextStyle(
                      fontSize: CalendarType.sheetTitle,
                      fontWeight: FontWeight.w600,
                      color: colors.text,
                    ),
                  ),
                ),
                if (!_isEditing && widget.voiceSatelliteId != null)
                  Padding(
                    padding: const EdgeInsets.only(right: YahkSpacing.x2),
                    child: FilledButton.tonalIcon(
                      onPressed: (_saving || _startingVoice)
                          ? null
                          : _startVoice,
                      icon: _startingVoice
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.mic, size: YahkIcon.sm),
                      label: const Text('Speak it'),
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.accent.withValues(alpha: 0.18),
                        foregroundColor: colors.accentText,
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close, color: colors.sheetIcon),
                ),
              ],
            ),
            const SizedBox(height: YahkSpacing.x4),

            // Event title
            TextField(
              controller: _titleController,
              enabled: !_saving,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.next,
              style: TextStyle(
                fontSize: CalendarType.sheetBody,
                color: colors.text,
              ),
              decoration: _fieldDecoration(
                colors,
                'Event title (e.g. Soccer practice)',
                icon: Icons.event_note,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: YahkSpacing.x4),

            // Calendar picker (locked to existing calendar while editing)
            if (!_isEditing && widget.writableSources.length > 1) ...[
              Wrap(
                spacing: YahkSpacing.x2,
                runSpacing: YahkSpacing.x2,
                children: [
                  for (final s in widget.writableSources)
                    _CalendarChoiceChip(
                      source: s,
                      selected: s.id == _selectedSource.id,
                      onTap: _saving
                          ? null
                          : () => setState(() => _selectedSource = s),
                    ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x4),
            ] else ...[
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: CalendarColors.fill(Color(_selectedSource.color)),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  Text(
                    'Calendar: ${_selectedSource.name}',
                    style: TextStyle(
                      fontSize: CalendarType.control,
                      color: colors.sheetSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x3),
            ],

            // All-day toggle
            Row(
              children: [
                Icon(Icons.wb_sunny_outlined,
                    size: YahkIcon.md, color: colors.sheetIcon),
                const SizedBox(width: YahkSpacing.x3),
                Expanded(
                  child: Text(
                    'All day',
                    style: TextStyle(
                      fontSize: CalendarType.sheetBody,
                      color: colors.text,
                    ),
                  ),
                ),
                Switch(
                  value: _allDay,
                  activeThumbColor: colors.accent,
                  onChanged: _saving ? null : (v) => setState(() => _allDay = v),
                ),
              ],
            ),
            const SizedBox(height: YahkSpacing.x2),

            // Date & time pills
            Wrap(
              spacing: YahkSpacing.x2,
              runSpacing: YahkSpacing.x2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _pickerPill(
                  colors: colors,
                  icon: Icons.calendar_today,
                  label: formatDateShort(_startDate),
                  onTap: _pickStartDate,
                ),
                if (_allDay) ...[
                  Text('to', style: TextStyle(color: colors.textMuted)),
                  _pickerPill(
                    colors: colors,
                    icon: Icons.calendar_today,
                    label: formatDateShort(_endDate),
                    onTap: _pickEndDate,
                  ),
                ] else ...[
                  _pickerPill(
                    colors: colors,
                    icon: Icons.schedule,
                    label: startTimeStr,
                    onTap: _pickStartTime,
                  ),
                  Text('–', style: TextStyle(color: colors.textMuted)),
                  _pickerPill(
                    colors: colors,
                    icon: Icons.schedule,
                    label: endTimeStr,
                    onTap: _pickEndTime,
                  ),
                ],
              ],
            ),

            // Quick duration chips (timed events only)
            if (!_allDay) ...[
              const SizedBox(height: YahkSpacing.x3),
              Wrap(
                spacing: YahkSpacing.x2,
                runSpacing: YahkSpacing.x2,
                children: [
                  for (final preset in _durationPresets)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: _durationMinutes == preset.minutes,
                      onSelected: _saving
                          ? null
                          : (_) => setState(() {
                                _endTime =
                                    _addMinutes(_startTime, preset.minutes);
                              }),
                      selectedColor: colors.accent.withValues(alpha: 0.25),
                      backgroundColor: colors.control,
                      side: BorderSide(
                        color: _durationMinutes == preset.minutes
                            ? colors.accent
                            : colors.sheetBorder,
                      ),
                      labelStyle: TextStyle(
                        fontSize: CalendarType.control,
                        fontWeight: _durationMinutes == preset.minutes
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: colors.text,
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: YahkSpacing.x4),

            // Recurring instance edit scope
            if (_isRecurringInstance) ...[
              Row(
                children: [
                  Icon(Icons.repeat, size: YahkIcon.md, color: colors.sheetIcon),
                  const SizedBox(width: YahkSpacing.x3),
                  Text(
                    'Apply to',
                    style: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight: FontWeight.w600,
                      color: colors.sheetSecondary,
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x3),
                  ChoiceChip(
                    label: const Text('This event'),
                    selected: !_applyToFuture,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => _applyToFuture = false),
                    selectedColor: colors.accent.withValues(alpha: 0.25),
                    backgroundColor: colors.control,
                    side: BorderSide(
                      color: !_applyToFuture ? colors.accent : colors.sheetBorder,
                    ),
                    labelStyle: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight:
                          !_applyToFuture ? FontWeight.w600 : FontWeight.w500,
                      color: colors.text,
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  ChoiceChip(
                    label: const Text('This & future'),
                    selected: _applyToFuture,
                    onSelected: _saving
                        ? null
                        : (_) => setState(() => _applyToFuture = true),
                    selectedColor: colors.accent.withValues(alpha: 0.25),
                    backgroundColor: colors.control,
                    side: BorderSide(
                      color: _applyToFuture ? colors.accent : colors.sheetBorder,
                    ),
                    labelStyle: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight:
                          _applyToFuture ? FontWeight.w600 : FontWeight.w500,
                      color: colors.text,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x4),
            ],

            // Repeat presets (create mode, or editing a series)
            if (!_isEditing || !_isRecurringInstance || _applyToFuture) ...[
              Row(
                children: [
                  Icon(Icons.repeat, size: YahkIcon.sm, color: colors.sheetIcon),
                  const SizedBox(width: YahkSpacing.x2),
                  Text(
                    'Repeat',
                    style: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight: FontWeight.w600,
                      color: colors.sheetSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x2),
              Wrap(
                spacing: YahkSpacing.x2,
                runSpacing: YahkSpacing.x2,
                children: [
                  for (final preset in CalendarRecurrence.values)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: _recurrence == preset,
                      onSelected: _saving
                          ? null
                          : (_) => setState(() => _recurrence = preset),
                      selectedColor: colors.accent.withValues(alpha: 0.25),
                      backgroundColor: colors.control,
                      side: BorderSide(
                        color: _recurrence == preset
                            ? colors.accent
                            : colors.sheetBorder,
                      ),
                      labelStyle: TextStyle(
                        fontSize: CalendarType.control,
                        fontWeight: _recurrence == preset
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: colors.text,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x4),
            ],

            // Optional location & notes
            TextField(
              controller: _locationController,
              enabled: !_saving,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              style: TextStyle(
                fontSize: CalendarType.sheetBody,
                color: colors.text,
              ),
              decoration: _fieldDecoration(
                colors,
                'Location (optional)',
                icon: Icons.place_outlined,
              ),
            ),
            const SizedBox(height: YahkSpacing.x3),
            TextField(
              controller: _notesController,
              enabled: !_saving,
              textCapitalization: TextCapitalization.sentences,
              maxLines: 2,
              style: TextStyle(
                fontSize: CalendarType.sheetBody,
                color: colors.text,
              ),
              decoration: _fieldDecoration(
                colors,
                'Notes (optional)',
                icon: Icons.notes,
              ),
            ),

            if (_error != null) ...[
              const SizedBox(height: YahkSpacing.x3),
              Text(
                _error!,
                style: TextStyle(
                  fontSize: CalendarType.control,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],

            const SizedBox(height: YahkSpacing.x5),
            SizedBox(
              height: CalendarSizes.control + 4,
              child: FilledButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  _isEditing
                      ? (_saving ? 'Saving…' : 'Save changes')
                      : (_saving ? 'Adding…' : 'Add event'),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: colors.text,
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(
                    fontFamily: CalendarType.family,
                    fontSize: CalendarType.sheetBody,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalendarChoiceChip extends StatelessWidget {
  const _CalendarChoiceChip({
    required this.source,
    required this.selected,
    required this.onTap,
  });

  final CalendarSource source;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final fill = CalendarColors.fill(Color(source.color));
    return Material(
      color: selected ? fill.withValues(alpha: 0.28) : colors.control,
      shape: StadiumBorder(
        side: BorderSide(
          color: selected ? fill : colors.sheetBorder,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: YahkSpacing.x3,
            vertical: YahkSpacing.x2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              ),
              const SizedBox(width: YahkSpacing.x2),
              Text(
                source.name,
                style: TextStyle(
                  fontSize: CalendarType.control,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: colors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
