import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../config/person.dart';
import '../../services/home_assistant_service.dart';
import '../../services/people.dart';
import '../../services/toast_service.dart';
import '../../services/voice_assistant_service.dart';
import '../../utils/time_format.dart';
import '../../app/theme/yahk_colors.dart';
import '../mealie/meal_plan_assign_dialog.dart' show iconForMealSlot;
import '../mealie/mealie_service.dart';
import '../../widgets/themed_background.dart';
import '../../widgets/yahk_empty_mascot.dart';
import 'calendar_actions.dart';
import 'calendar_event_editor_sheet.dart';
import 'calendar_import_dialog.dart';
import 'calendar_layout.dart';
import 'calendar_month_view.dart';
import 'calendar_people_view.dart';
import 'calendar_providers.dart';
import 'calendar_time_grid.dart';
import 'calendar_widgets.dart';
import 'models.dart';

/// Family calendar: day/agenda, 3-day, week and month over every enabled
/// source, with touch-to-create, voice-add (via HA Assist), and delete on
/// writable Home Assistant calendars. Ranges change with the header arrows
/// only — a horizontal swipe belongs to HubShell's PageView.
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key, this.isActive = false});

  final bool isActive;

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Null until the user picks one; until then the configured default.
  CalendarView? _view;
  DateTime _anchor = dateOnly(DateTime.now());

  /// Sources hidden from the legend. On screen only, never saved.
  final Set<String> _hidden = {};
  DateTime _now = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) _startClock();
  }

  @override
  void didUpdateWidget(CalendarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      setState(() => _now = DateTime.now());
      _startClock();
    } else if (!widget.isActive && oldWidget.isActive) {
      _clock?.cancel();
      _clock = null;
    }
  }

  void _startClock() {
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  CalendarView get _selectedView =>
      _view ??
      CalendarView.fromConfig(ref.read(hubConfigProvider).calendarDefaultView);

  void _go(CalendarView view, DateTime anchor) {
    setState(() {
      _view = view;
      _anchor = dateOnly(anchor);
    });
    _ensureWindow(view, _anchor);
  }

  /// Moves [calendarWindowProvider] when the page leaves it. Covers the
  /// 3-day fallback of week and day/agenda's seven-day list as well.
  void _ensureWindow(CalendarView view, DateTime anchor) {
    final DateTime start;
    final DateTime end;
    if (view == CalendarView.month) {
      final r = visibleRange(view, anchor);
      start = r.start;
      end = r.end;
    } else {
      final r = visibleRange(view, anchor);
      start = r.start.isBefore(anchor) ? r.start : anchor;
      final week = addDays(anchor, 7);
      end = r.end.isAfter(week) ? r.end : week;
    }
    final window = ref.read(calendarWindowProvider);
    if (!start.isBefore(window.start) && !end.isAfter(window.end)) return;
    final moved = defaultCalendarWindow(start);
    ref.read(calendarWindowProvider.notifier).state = DateTimeRange(
      start: moved.start,
      end: moved.end.isBefore(end) ? end : moved.end,
    );
  }

  void _setView(CalendarView view) {
    final today = dateOnly(DateTime.now());
    // Leaving month keeps today when it is in the month shown.
    final anchor =
        _selectedView == CalendarView.month &&
            today.year == _anchor.year &&
            today.month == _anchor.month
        ? today
        : _anchor;
    _go(view, anchor);
  }

  Future<void> _openCreateEvent({
    required List<CalendarSource> writableSources,
    required bool use24h,
    required String? voiceSatelliteId,
    DateTime? initialDate,
    TimeOfDay? initialTime,
    String? initialSourceId,
  }) async {
    if (writableSources.isEmpty) return;
    final ha = ref.read(homeAssistantServiceProvider);
    final created = await showCalendarEventEditorSheet(
      context: context,
      ha: ha,
      writableSources: writableSources,
      use24h: use24h,
      initialDate: initialDate,
      initialTime: initialTime,
      initialSourceId: initialSourceId,
      voiceSatelliteId: voiceSatelliteId,
      onVoiceStarted: () {
        ref.read(toastProvider.notifier).show(
              'Listening for your calendar event…',
              icon: Icons.mic,
            );
      },
    );
    if (created == true && mounted) {
      ref.read(calendarRefreshTickProvider.notifier).state++;
      ref.read(toastProvider.notifier).show(
            'Event added',
            icon: Icons.event_available,
            type: ToastType.success,
          );
    }
  }

  Future<void> _openEditEvent({
    required CalendarEvent event,
    required CalendarSource source,
    required bool use24h,
  }) async {
    final ha = ref.read(homeAssistantServiceProvider);
    final updated = await showCalendarEventEditorSheet(
      context: context,
      ha: ha,
      writableSources: [source],
      use24h: use24h,
      editingEvent: event,
    );
    if (updated == true && mounted) {
      ref.read(calendarRefreshTickProvider.notifier).state++;
      ref.read(toastProvider.notifier).show(
            'Event updated',
            icon: Icons.edit_calendar,
            type: ToastType.success,
          );
    }
  }

  Future<void> _startVoiceAdd({
    required List<CalendarSource> writableSources,
    required String satelliteId,
    required bool use24h,
    DateTime? prefillDate,
  }) async {
    final ha = ref.read(homeAssistantServiceProvider);
    final reply = await startVoiceCalendarAdd(
      ha: ha,
      satelliteEntityId: satelliteId,
      writableSources: writableSources,
      prefillDate: prefillDate,
      preferredSource: writableSources.firstOrNull,
      use24h: use24h,
    );
    if (!mounted) return;
    if (reply.success) {
      ref.read(toastProvider.notifier).show(
            'Listening for your calendar event…',
            icon: Icons.mic,
          );
    } else {
      ref.read(toastProvider.notifier).show(
            reply.errorMessage ?? 'Could not start voice assistant',
            type: ToastType.error,
          );
    }
  }

  Future<bool> _deleteEvent(CalendarEvent event) async {
    final sources = ref.read(hubConfigProvider).calendarSources;
    final source = sources.where((s) => s.id == event.sourceId).firstOrNull;
    if (source == null || source.kind != CalendarSourceKind.ha) return false;
    final ha = ref.read(homeAssistantServiceProvider);
    final reply = await deleteHaCalendarEvent(
      ha: ha,
      entityId: source.entityId,
      uid: event.uid,
      recurrenceId: event.recurrenceId,
    );
    if (!mounted) return reply.success;
    if (reply.success) {
      ref.read(calendarRefreshTickProvider.notifier).state++;
      ref.read(toastProvider.notifier).show(
            'Event deleted',
            icon: Icons.delete_outline,
            type: ToastType.success,
          );
      return true;
    }
    ref.read(toastProvider.notifier).show(
          reply.errorMessage ?? 'Could not delete event',
          type: ToastType.error,
        );
    return false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final sources = ref.watch(
      hubConfigProvider.select((c) => c.calendarSources),
    );
    final enabled = sources.where((s) => s.enabled).toList();
    if (enabled.isEmpty) return const _NotConfigured();

    // Watch only the HA calendar entities we care about so unrelated sensor
    // ticks do not rebuild the calendar grid.
    final ha = ref.watch(homeAssistantServiceProvider);
    for (final s in enabled) {
      if (s.kind == CalendarSourceKind.ha && s.entityId.isNotEmpty) {
        ref.watch(haEntityProvider(s.entityId));
      }
    }
    final voice = ref.watch(voiceAssistantServiceProvider);
    ref.watch(voiceAssistantStateProvider);
    final satId = voice.satelliteEntityId;
    if (satId != null && satId.isNotEmpty) {
      ref.watch(haEntityProvider(satId));
    }

    final writable = writableCalendarSources(enabled, ha.entities);
    final importEnabled = ref.watch(
      hubConfigProvider.select((c) => c.calendarImportEnabled),
    );
    final canImport = importEnabled &&
        writable.isNotEmpty &&
        (ref.watch(haConnectedProvider).valueOrNull ?? ha.isConnected);
    final voiceSatelliteId = activeVoiceSatelliteId(voice, ha.entities);

    // The view the user picked or, until then, the configured default.
    final selected =
        _view ??
        CalendarView.fromConfig(
          ref.watch(hubConfigProvider.select((c) => c.calendarDefaultView)),
        );
    final use24h = ref.watch(hubConfigProvider.select((c) => c.use24HourClock));
    final merged = ref.watch(calendarEventsProvider);
    final events = merged.events
        .where((e) => !_hidden.contains(e.sourceId))
        .toList();

    final sourceMap = {for (final s in enabled) s.id: s};
    final visibleSources =
        enabled.where((s) => !_hidden.contains(s.id)).toList();
    final people = selected == CalendarView.people
        ? _peopleOf(visibleSources)
        : const <String, PersonView>{};
    final ctx = CalendarViewContext(
      sources: sourceMap,
      use24h: use24h,
      now: _now,
      writableSourceIds: writable.map((s) => s.id).toSet(),
      onCreateEvent: writable.isEmpty
          ? null
          : (date, time, {sourceId}) => _openCreateEvent(
                writableSources: writable,
                use24h: use24h,
                voiceSatelliteId: voiceSatelliteId,
                initialDate: date,
                initialTime: time,
                initialSourceId: sourceId,
              ),
      canEditEvent: (event) {
        final s = sourceMap[event.sourceId];
        return s != null && canUpdateOnSource(s, ha.entities);
      },
      onEditEvent: (event) {
        final s = sourceMap[event.sourceId];
        if (s == null) return;
        _openEditEvent(event: event, source: s, use24h: use24h);
      },
      canDeleteEvent: (event) {
        final s = sourceMap[event.sourceId];
        return s != null && canDeleteOnSource(s, ha.entities);
      },
      onDeleteEvent: _deleteEvent,
    );

    return ThemedBackground.screen(
      child: DefaultTextStyle.merge(
        style: CalendarType.of(context),
        child: LayoutBuilder(
          builder: (context, c) {
            final narrow = c.maxWidth < kCalendarNarrowWidth;
            final view = selected == CalendarView.week && narrow
                ? CalendarView.threeDay
                : selected;
            final range = visibleRange(view, _anchor);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(
                  narrow: narrow,
                  view: view,
                  label: rangeLabel(view, _anchor, range),
                  sources: enabled,
                  status: merged.sources,
                  hidden: _hidden,
                  onPrev: () => _go(selected, stepAnchor(view, _anchor, -1)),
                  onNext: () => _go(selected, stepAnchor(view, _anchor, 1)),
                  onToday: () => _go(selected, DateTime.now()),
                  onView: _setView,
                  onToggle: (id) => setState(
                    () => _hidden.contains(id)
                        ? _hidden.remove(id)
                        : _hidden.add(id),
                  ),
                  onImport: canImport
                      ? () => showCalendarImportDialog(context, ref)
                      : null,
                  onAdd: writable.isEmpty
                      ? null
                      : () => _openCreateEvent(
                            writableSources: writable,
                            use24h: use24h,
                            voiceSatelliteId: voiceSatelliteId,
                            initialDate: _anchor,
                          ),
                  onVoiceAdd: (writable.isEmpty || voiceSatelliteId == null)
                      ? null
                      : () => _startVoiceAdd(
                            writableSources: writable,
                            satelliteId: voiceSatelliteId,
                            use24h: use24h,
                          ),
                ),
                _StatusBanners(
                  sources: enabled,
                  status: merged.sources,
                  use24h: use24h,
                ),
                const _TodayMealsStrip(),
                Divider(height: 1, color: CalendarColors.of(context).divider),
                Expanded(
                  child: _body(
                    view,
                    range,
                    visibleSources,
                    people,
                    events,
                    ctx,
                    narrow,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The people [sources] belong to, by id, for the People view's columns.
  Map<String, PersonView> _peopleOf(List<CalendarSource> sources) {
    final all = ref.watch(hubConfigProvider.select((c) => c.people));
    final views = <String, PersonView>{};
    for (final s in sources) {
      final person = personById(all, s.personId);
      if (person == null || views.containsKey(person.id)) continue;
      views[person.id] =
          ref.watch(personViewProvider(person.id)) ?? PersonView(person);
    }
    return views;
  }

  Widget _body(
    CalendarView view,
    DateTimeRange range,
    List<CalendarSource> visibleSources,
    Map<String, PersonView> people,
    List<CalendarEvent> events,
    CalendarViewContext ctx,
    bool narrow,
  ) {
    final key = ValueKey('${view.name}-${range.start}');
    switch (view) {
      case CalendarView.people:
        return CalendarPeopleView(
          key: key,
          day: range.start,
          sources: visibleSources,
          people: people,
          events: events,
          ctx: ctx,
        );
      case CalendarView.month:
        return CalendarMonthView(
          key: key,
          month: _anchor,
          events: events,
          ctx: ctx,
        );
      case CalendarView.threeDay:
      case CalendarView.week:
        final days = [
          for (var d = range.start; d.isBefore(range.end); d = addDays(d, 1)) d,
        ];
        return CalendarTimeGrid(key: key, days: days, events: events, ctx: ctx);
      case CalendarView.day:
        final grid = CalendarTimeGrid(
          key: key,
          days: [range.start],
          events: events,
          ctx: ctx,
        );
        final agenda = CalendarAgenda(
          start: range.start,
          events: events,
          ctx: ctx,
        );
        if (narrow) {
          return Column(
            children: [
              Expanded(child: grid),
              Divider(height: 1, color: CalendarColors.of(context).divider),
              Expanded(child: agenda),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: grid),
            VerticalDivider(width: 1, color: CalendarColors.of(context).divider),
            Expanded(child: agenda),
          ],
        );
    }
  }
}

class _TodayMealsStrip extends ConsumerWidget {
  const _TodayMealsStrip();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final meals = ref.watch(mealieTodayMealPlanProvider).valueOrNull;
    if (meals == null || meals.isEmpty) return const SizedBox.shrink();
    final c = context.yahkColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x4,
        vertical: YahkSpacing.x2,
      ),
      color: c.accent.withValues(alpha: 0.08),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Icon(Icons.restaurant_menu, size: 15, color: c.accentText),
            const SizedBox(width: 8),
            Text(
              "Today's meals:",
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: c.accentText,
              ),
            ),
            const SizedBox(width: 10),
            for (var i = 0; i < meals.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text('•', style: TextStyle(color: c.textMuted)),
                ),
              Icon(iconForMealSlot(meals[i].slot),
                  size: 14, color: c.textSecondary),
              const SizedBox(width: 4),
              Text(
                '${meals[i].slotLabel}: ${meals[i].displayName}',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: c.text,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NotConfigured extends StatelessWidget {
  const _NotConfigured();

  @override
  Widget build(BuildContext context) => ThemedBackground.screen(
    child: DefaultTextStyle.merge(
      style: CalendarType.of(context),
      child: Center(
        child: Padding(
          padding: YahkSpacing.allX6,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const YahkEmptyMascot(YahkEmptyMascotKind.calendar),
              const SizedBox(height: YahkSpacing.x4),
              Text(
                'Calendar not configured',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: YahkFont.headline,
                  fontWeight: FontWeight.w600,
                  color: CalendarColors.of(context).text,
                ),
              ),
              const SizedBox(height: YahkSpacing.x3),
              Text(
                'Add a Home Assistant calendar or an ICS link in '
                'Settings › Calendar.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: YahkFont.bodyLg,
                  height: CalendarType.bodyHeight,
                  color: CalendarColors.of(context).sheetSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.narrow,
    required this.view,
    required this.label,
    required this.sources,
    required this.status,
    required this.hidden,
    required this.onPrev,
    required this.onNext,
    required this.onToday,
    required this.onView,
    required this.onToggle,
    this.onAdd,
    this.onImport,
    this.onVoiceAdd,
  });

  final bool narrow;
  final CalendarView view;
  final String label;
  final List<CalendarSource> sources;
  final Map<String, SourceEvents> status;
  final Set<String> hidden;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final void Function(CalendarView) onView;
  final void Function(String sourceId) onToggle;
  final VoidCallback? onAdd;
  final VoidCallback? onImport;
  final VoidCallback? onVoiceAdd;

  @override
  Widget build(BuildContext context) {
    final controlStyle = IconButton.styleFrom(
      backgroundColor: CalendarColors.of(context).control,
      foregroundColor: CalendarColors.of(context).text,
      fixedSize: const Size.square(CalendarSizes.control),
    );
    final nav = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Previous',
          style: controlStyle,
          iconSize: YahkIcon.md,
          icon: const Icon(Icons.chevron_left),
          onPressed: onPrev,
        ),
        const SizedBox(width: YahkSpacing.x2),
        TextButton(
          onPressed: onToday,
          style: TextButton.styleFrom(
            backgroundColor: CalendarColors.of(context).control,
            foregroundColor: CalendarColors.of(context).text,
            minimumSize: const Size(0, CalendarSizes.control),
            padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x5),
            shape: const StadiumBorder(),
          ),
          child: const Text(
            'Today',
            style: TextStyle(
              fontFamily: CalendarType.family,
              fontSize: CalendarType.today,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: YahkSpacing.x2),
        IconButton(
          tooltip: 'Next',
          style: controlStyle,
          iconSize: YahkIcon.md,
          icon: const Icon(Icons.chevron_right),
          onPressed: onNext,
        ),
      ],
    );
    // The year reads as context, so it steps back.
    final year = RegExp(r'^(.*?)(,? \d{4})$').firstMatch(label);
    final title = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: year?.group(1) ?? label),
          if (year != null)
            TextSpan(
              text: year.group(2),
              style: TextStyle(
                fontWeight: FontWeight.w400,
                color: CalendarColors.of(context).textDim,
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: CalendarType.title,
        fontWeight: FontWeight.w600,
        color: CalendarColors.of(context).text,
      ),
    );
    final pills = Wrap(
      spacing: YahkSpacing.x2,
      runSpacing: YahkSpacing.x2,
      children: [
        for (final s in sources)
          _SourcePill(
            source: s,
            status: status[s.id] ?? const SourceEvents(),
            hidden: hidden.contains(s.id),
            onTap: () => onToggle(s.id),
          ),
      ],
    );
    final switcher = _ViewSwitcher(view: view, narrow: narrow, onView: onView);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: CalendarSizes.headerRow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              YahkSpacing.x4,
              0,
              YahkSpacing.x4,
              0,
            ),
            child: Row(
              children: [
                nav,
                const SizedBox(width: YahkSpacing.x5),
                Expanded(child: title),
                if (onImport != null) ...[
                  const SizedBox(width: YahkSpacing.x2),
                  if (narrow)
                    IconButton(
                      tooltip: 'Import from phone',
                      style: controlStyle,
                      icon: const Icon(Icons.qr_code),
                      onPressed: onImport,
                    )
                  else
                    TextButton.icon(
                      onPressed: onImport,
                      icon: const Icon(Icons.qr_code),
                      label: const Text('Import from phone'),
                      style: TextButton.styleFrom(
                        backgroundColor: CalendarColors.of(context).control,
                        foregroundColor: CalendarColors.of(context).text,
                        minimumSize: const Size(0, CalendarSizes.control),
                      ),
                    ),
                ],
                if (onVoiceAdd != null) ...[
                  const SizedBox(width: YahkSpacing.x2),
                  IconButton(
                    tooltip: 'Add event by voice',
                    style: IconButton.styleFrom(
                      backgroundColor: CalendarColors.of(context)
                          .accent
                          .withValues(alpha: 0.18),
                      foregroundColor: CalendarColors.of(context).accentText,
                      fixedSize: const Size.square(CalendarSizes.control),
                    ),
                    iconSize: YahkIcon.md,
                    icon: const Icon(Icons.mic),
                    onPressed: onVoiceAdd,
                  ),
                ],
                if (onAdd != null) ...[
                  const SizedBox(width: YahkSpacing.x2),
                  if (narrow)
                    IconButton(
                      tooltip: 'Add event',
                      style: IconButton.styleFrom(
                        backgroundColor: CalendarColors.of(context).accent,
                        foregroundColor: CalendarColors.of(context).text,
                        fixedSize: const Size.square(CalendarSizes.control),
                      ),
                      iconSize: YahkIcon.md,
                      icon: const Icon(Icons.add),
                      onPressed: onAdd,
                    )
                  else
                    FilledButton.icon(
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: YahkIcon.md),
                      label: const Text('Add'),
                      style: FilledButton.styleFrom(
                        backgroundColor: CalendarColors.of(context).accent,
                        foregroundColor: CalendarColors.of(context).text,
                        minimumSize: const Size(0, CalendarSizes.control),
                        padding: const EdgeInsets.symmetric(
                          horizontal: YahkSpacing.x4,
                        ),
                        shape: const StadiumBorder(),
                        textStyle: const TextStyle(
                          fontFamily: CalendarType.family,
                          fontSize: CalendarType.today,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            YahkSpacing.x4,
            0,
            YahkSpacing.x4,
            YahkSpacing.x3,
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: YahkSpacing.x3,
            runSpacing: YahkSpacing.x2,
            children: [pills, switcher],
          ),
        ),
      ],
    );
  }
}

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({
    required this.view,
    required this.narrow,
    required this.onView,
  });

  final CalendarView view;
  final bool narrow;
  final void Function(CalendarView) onView;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: CalendarColors.of(context).segmentTrack,
        borderRadius: BorderRadius.circular(CalendarSizes.segment),
      ),
      padding: const EdgeInsets.all(YahkSpacing.x1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in CalendarView.values)
            _segment(context, v, narrow && v == CalendarView.week),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, CalendarView v, bool fallsBack) {
    final selected = v == view;
    final button = Material(
      textStyle: CalendarType.of(context),
      color: selected ? CalendarColors.of(context).accent : Colors.transparent,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => onView(v),
        child: Container(
          height: CalendarSizes.segment,
          constraints: const BoxConstraints(
            minWidth: CalendarSizes.segmentMinWidth,
          ),
          padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x3),
          alignment: Alignment.center,
          child: Text(
            v.label,
            style: TextStyle(
              fontSize: CalendarType.control,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: fallsBack ? CalendarColors.of(context).textFaint : CalendarColors.of(context).text,
            ),
          ),
        ),
      ),
    );
    if (!fallsBack) return button;
    return Tooltip(
      message: 'Week view needs a wider screen; showing 3 days',
      child: button,
    );
  }
}

/// A source as a pill in its fill colour, with its initial. Tapping hides
/// its events on screen only; a hidden pill turns to an outline.
class _SourcePill extends StatelessWidget {
  const _SourcePill({
    required this.source,
    required this.status,
    required this.hidden,
    required this.onTap,
  });

  final CalendarSource source;
  final SourceEvents status;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fill = CalendarColors.fill(Color(source.color));
    final name = source.name.isNotEmpty ? source.name : source.id;
    final (icon, note) = switch (status.status) {
      SourceStatus.loading => (Icons.sync, 'loading'),
      SourceStatus.ok => (null, null),
      SourceStatus.stale => (Icons.history, 'not up to date'),
      SourceStatus.error => (Icons.error_outline, 'error'),
    };
    final foreground = hidden
        ? CalendarColors.of(context).pillOffText
        : CalendarColors.of(context).onFill;
    final shape = StadiumBorder(
      side: hidden
          ? BorderSide(
              color: CalendarColors.of(context).pillOffOutline,
              width: CalendarSizes.outline,
            )
          : BorderSide.none,
    );
    return Tooltip(
      message: [name, ?note, if (hidden) 'hidden'].join(' · '),
      child: Material(
        textStyle: CalendarType.of(context),
        color: hidden ? Colors.transparent : fill,
        shape: shape,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: Container(
            height: CalendarSizes.pill,
            padding: const EdgeInsets.fromLTRB(
              (CalendarSizes.pill - CalendarSizes.pillAvatar) / 2,
              0,
              YahkSpacing.x4,
              0,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: CalendarSizes.pillAvatar,
                  height: CalendarSizes.pillAvatar,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: hidden
                        ? CalendarColors.of(context).pillOffAvatar
                        : CalendarColors.of(context).pillAvatar,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    sourceInitial(name),
                    style: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight: FontWeight.w700,
                      color: foreground,
                    ),
                  ),
                ),
                const SizedBox(width: YahkSpacing.x2),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: CalendarSizes.pillMaxText,
                  ),
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: CalendarType.control,
                      fontWeight: FontWeight.w600,
                      color: foreground,
                      decoration: hidden ? TextDecoration.lineThrough : null,
                      decorationColor: foreground,
                    ),
                  ),
                ),
                if (icon != null) ...[
                  const SizedBox(width: YahkSpacing.x2),
                  Icon(icon, size: YahkIcon.sm, color: foreground),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One banner per source that is stale or failing, so an empty day reads
/// as "can't reach" rather than "nothing on".
class _StatusBanners extends StatelessWidget {
  const _StatusBanners({
    required this.sources,
    required this.status,
    required this.use24h,
  });

  final List<CalendarSource> sources;
  final Map<String, SourceEvents> status;
  final bool use24h;

  @override
  Widget build(BuildContext context) {
    final banners = <Widget>[];
    for (final s in sources) {
      final st = status[s.id];
      if (st == null) continue;
      final name = s.name.isNotEmpty ? s.name : s.id;
      final String headline;
      final String? detail;
      final Color color;
      final Color fill;
      final Color border;
      final IconData icon;
      switch (st.status) {
        case SourceStatus.loading:
        case SourceStatus.ok:
          continue;
        case SourceStatus.stale:
          headline = st.lastOk == null
              ? "$name can't update"
              : "$name can't update — showing events from "
                    '${formatTime(st.lastOk!.toLocal(), use24h)}';
          detail = st.error;
          color = CalendarColors.of(context).stale;
          fill = CalendarColors.of(context).staleFill;
          border = CalendarColors.of(context).staleBorder;
          icon = Icons.history;
        case SourceStatus.error:
          headline = "$name can't be reached";
          detail = st.error;
          color = CalendarColors.of(context).error;
          fill = CalendarColors.of(context).errorFill;
          border = CalendarColors.of(context).errorBorder;
          icon = Icons.error_outline;
      }
      banners.add(
        Container(
          constraints: const BoxConstraints(minHeight: CalendarSizes.banner),
          margin: const EdgeInsets.only(bottom: YahkSpacing.x2),
          padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x4),
          decoration: BoxDecoration(
            color: fill,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(CalendarRadii.banner),
          ),
          child: Row(
            children: [
              Icon(icon, size: YahkIcon.sm, color: color),
              const SizedBox(width: YahkSpacing.x3),
              Flexible(
                child: Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: CalendarType.banner,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
              if (detail != null) ...[
                const SizedBox(width: YahkSpacing.x3),
                Expanded(
                  child: Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: CalendarType.banner,
                      color: CalendarColors.of(context).bannerDetail,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (banners.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        YahkSpacing.x4,
        0,
        YahkSpacing.x4,
        YahkSpacing.x1,
      ),
      child: Column(children: banners),
    );
  }
}
