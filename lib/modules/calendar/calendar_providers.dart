import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/hub_config.dart';
import '../../services/home_assistant_service.dart';
import 'ha_calendar_source.dart';
import 'ics_calendar_source.dart';
import 'models.dart';

/// The default window around [now]: from the start of last week (Monday) to
/// the end of next month.
DateTimeRange defaultCalendarWindow(DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final weekStart = DateTime(today.year, today.month, today.day - (today.weekday - 1));
  return DateTimeRange(
    start: DateTime(weekStart.year, weekStart.month, weekStart.day - 7),
    end: DateTime(now.year, now.month + 2, 1),
  );
}

/// The range the calendar is showing. One shared window for every view and
/// the ambient glance; a change resubscribes every source.
final calendarWindowProvider = StateProvider<DateTimeRange>((ref) {
  Timer? timer;
  void scheduleMidnight() {
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day + 1);
    timer = Timer(next.difference(now) + const Duration(seconds: 1), () {
      final window = ref.controller.state;
      final today = DateTime.now();
      // Follow "today" once it leaves the window's second week; a window the
      // user paged away from today stays where it is.
      final lagging = !today.isBefore(window.start.add(const Duration(days: 14)));
      if (lagging) ref.controller.state = defaultCalendarWindow(today);
      scheduleMidnight();
    });
  }

  scheduleMidnight();
  ref.onDispose(() => timer?.cancel());
  return defaultCalendarWindow(DateTime.now());
});

/// Bumped after creating or deleting an event on an HA calendar so REST-polled
/// HA calendars refresh immediately without waiting for the next poll interval.
final calendarRefreshTickProvider = StateProvider<int>((ref) => 0);

/// The HTTP client ICS sources fetch with; tests override it.
final icsDioProvider = Provider<Dio>((ref) => IcsCalendarSource.newDio());

/// Events of one configured source over [calendarWindowProvider]. Rebuilt
/// when the source's config entry changes. A window change resubscribes an
/// HA source and re-expands an ICS source without refetching it.
final calendarSourceEventsProvider =
    StreamProvider.family<SourceEvents, String>((ref, sourceId) {
  final source = ref.watch(hubConfigProvider.select((c) {
    for (final s in c.calendarSources) {
      if (s.id == sourceId) return s;
    }
    return null;
  }));
  if (source == null) {
    return Stream.value(const SourceEvents(
        status: SourceStatus.error, error: 'Calendar source not configured'));
  }
  // This provider outlives the views that stop watching a disabled source,
  // so build nothing for it: no fetch, no poll, no HA subscription.
  if (!source.enabled) return Stream.value(const SourceEvents());
  final pollMinutes =
      ref.watch(hubConfigProvider.select((c) => c.calendarIcsPollMinutes));

  switch (source.kind) {
    case CalendarSourceKind.ha:
      ref.watch(calendarRefreshTickProvider);
      final window = ref.watch(calendarWindowProvider);
      final ha = ref.watch(homeAssistantServiceProvider);
      final haUrl = ref.watch(hubConfigProvider.select((c) => c.haUrl));
      final haToken = ref.watch(hubConfigProvider.select((c) => c.haToken));
      final haSource = HaCalendarSource(
        ha: ha,
        source: source,
        window: window,
        haUrl: haUrl,
        haToken: haToken,
        pollInterval: Duration(minutes: pollMinutes),
      );
      ref.onDispose(haSource.dispose);
      return haSource.stream;
    case CalendarSourceKind.ics:
      final icsSource = IcsCalendarSource(
        source: source,
        window: ref.read(calendarWindowProvider),
        pollInterval: Duration(minutes: pollMinutes),
        dio: ref.watch(icsDioProvider),
      );
      ref.listen(
          calendarWindowProvider, (_, window) => icsSource.window = window);
      ref.onDispose(icsSource.dispose);
      return icsSource.stream;
  }
});

/// Every enabled source's events, merged and sorted, with each source's
/// status for the legend.
class MergedEvents {
  /// Sorted by start, all-day first, then source order.
  final List<CalendarEvent> events;

  /// Keyed by source id, in source order.
  final Map<String, SourceEvents> sources;

  const MergedEvents({this.events = const [], this.sources = const {}});
}

final calendarEventsProvider = Provider<MergedEvents>((ref) {
  final enabled = ref
      .watch(hubConfigProvider.select((c) => c.calendarSources))
      .where((s) => s.enabled)
      .toList();
  final order = {for (var i = 0; i < enabled.length; i++) enabled[i].id: i};

  final sources = <String, SourceEvents>{};
  final events = <CalendarEvent>[];
  for (final source in enabled) {
    final value = ref.watch(calendarSourceEventsProvider(source.id));
    final status = value.when(
      data: (v) => v,
      loading: () => const SourceEvents(),
      error: (e, _) =>
          SourceEvents(status: SourceStatus.error, error: e.toString()),
    );
    sources[source.id] = status;
    events.addAll(status.events);
  }

  events.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    if (byStart != 0) return byStart;
    if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
    return order[a.sourceId]!.compareTo(order[b.sourceId]!);
  });
  return MergedEvents(events: events, sources: sources);
});

/// One occurrence with every source it sits on: an invite shared to several
/// people's calendars arrives once per calendar with the same `uid`.
class SharedEvent {
  const SharedEvent(this.event, this.copies);

  /// The copy that is shown, opened, edited and deleted.
  final CalendarEvent event;

  /// Every copy, in merge order; [event] is one of them.
  final List<CalendarEvent> copies;

  /// The sources the copies came from, in merge order, each once.
  List<String> get sourceIds => {for (final c in copies) c.sourceId}.toList();

  bool get isShared => sourceIds.length > 1;
}

/// Groups [events] (in merge order) into occurrences. Copies match on `uid`
/// and start: Google's `recurrence_id` is its per-calendar instance id, so it
/// differs between calendars (docs/specs/2026-10-14-calendar-module-design.md,
/// "Shared events"). An event without a `uid` is never grouped. The shown copy
/// is the first one [prefer] accepts, else the first.
List<SharedEvent> groupSharedEvents(
  List<CalendarEvent> events, {
  bool Function(CalendarEvent e)? prefer,
}) {
  final groups = <Object, List<CalendarEvent>>{};
  for (final e in events) {
    final key = e.uid.isEmpty ? e : (e.uid, e.allDay, e.start);
    (groups[key] ??= []).add(e);
  }
  return [
    for (final copies in groups.values)
      SharedEvent(
        prefer == null
            ? copies.first
            : copies.firstWhere(prefer, orElse: () => copies.first),
        copies,
      ),
  ];
}
