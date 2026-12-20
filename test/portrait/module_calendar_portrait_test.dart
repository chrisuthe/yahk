import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/config/person.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/modules/calendar/calendar_providers.dart';
import 'package:yahk/modules/calendar/models.dart';
import 'package:yahk/plugins/network/network_plugin.dart';
import 'package:yahk/services/calendar_import.dart';
import 'package:yahk/services/home_assistant_service.dart';
import 'package:yahk/services/hostname_service.dart';

import '../modules/calendar/calendar_fixtures.dart';
import 'module_support.dart';
import 'portrait_harness.dart';

class _FakeImport implements CalendarImport {
  @override
  String issueCode() => 'example-only-not-a-pairing-code';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final screen = staticModule('calendar').buildScreen(isActive: true);
  final now = DateTime.now();
  final events = denseEvents(DateTime(now.year, now.month, now.day));

  testLayouts('phone import needs a writable calendar and opt-in', (
    tester,
    canvas,
  ) async {
    await pumpModule(
      tester,
      screen,
      config: calendarConfig(),
      overrides: [
        calendarEventsProvider.overrideWithValue(merged(events)),
        homeAssistantServiceProvider.overrideWithValue(
          FakeHomeAssistant([
            HaEntity(
              entityId: kFamily.entityId,
              state: 'off',
              attributes: const {'supported_features': 1},
              lastChanged: now,
            ),
          ]),
        ),
        calendarImportProvider.overrideWithValue(_FakeImport()),
        hostnameProvider.overrideWithValue('yahk'),
        deviceIpProvider.overrideWith((_) async => '192.0.2.1'),
      ],
    );
    final notifier = ProviderScope.containerOf(
      tester.element(find.byWidget(screen)),
    ).read(hubConfigProvider.notifier);
    final button = find.byIcon(Icons.qr_code);
    expect(button, findsNothing);
    await notifier.update(
      (c) => c.copyWith(calendarImportEnabled: true, calendarSources: [kSchool]),
    );
    await tester.pump();
    expect(button, findsNothing);
    await notifier.update((c) => c.copyWith(calendarSources: [kFamily, kSchool]));
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('http://192.0.2.1:8090/calendar/import'), findsOneWidget);
    expect(find.text('http://yahk.local:8090/calendar/import'), findsOneWidget);
    await tester.pump(const Duration(minutes: 5));
    expect(find.byType(QrImageView), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  Future<void> pumpCalendar(
    WidgetTester tester,
    String view, {
    MergedEvents? data,
  }) {
    return pumpModule(
      tester,
      screen,
      config: calendarConfig(view: view),
      overrides: [
        calendarEventsProvider.overrideWithValue(data ?? merged(events)),
      ],
    );
  }

  testLayouts('calendar before any source is enabled', (tester, canvas) async {
    await pumpModule(tester, screen);
    expect(find.text('Calendar not configured'), findsOneWidget);
  });

  for (final view in ['day', '3day', 'week', 'month']) {
    testLayouts('calendar $view view with a dense week', (
      tester,
      canvas,
    ) async {
      await pumpCalendar(tester, view);
      expect(find.text('Today'), findsOneWidget);
      expect(find.byTooltip('Family'), findsOneWidget);
      // Wide month draws it as a bar; narrow month lists today under the
      // grid; the time grids put it in the all-day band.
      expect(find.text('School break'), findsWidgets);

      if (view != 'month') {
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -600),
        );
        await tester.pump();
      }
    });
  }

  testLayouts('calendar week view with every source failing', (
    tester,
    canvas,
  ) async {
    await pumpCalendar(
      tester,
      'week',
      data: merged(
        events,
        family: SourceEvents(
          events: events,
          status: SourceStatus.stale,
          lastOk: DateTime(2026, 10, 14, 10, 42),
          error: 'Home Assistant connection lost while refreshing',
        ),
        school: const SourceEvents(
          status: SourceStatus.error,
          error:
              'HTTP 404 from school.invalid: the calendar feed was '
              'not found at the configured address',
        ),
      ),
    );
    expect(find.byIcon(Icons.error_outline), findsWidgets);
    expect(find.byIcon(Icons.history), findsWidgets);
  });

  for (final layout in ['Cards', 'Timeline']) {
    testLayouts('calendar people view, ${layout.toLowerCase()}', (
      tester,
      canvas,
    ) async {
      const ava = Person(id: 'person:ava', name: 'Ava');
      final today = DateTime(now.year, now.month, now.day);
      CalendarEvent shared(String sourceId) => CalendarEvent(
        sourceId: sourceId,
        uid: 'shared-recital',
        summary: 'Recital',
        allDay: false,
        start: DateTime(today.year, today.month, today.day, 18).toUtc(),
        end: DateTime(today.year, today.month, today.day, 19).toUtc(),
      );
      final withShared = [...events, shared(kFamily.id), shared(kSchool.id)];
      await pumpModule(
        tester,
        screen,
        config: calendarConfig(view: 'people').copyWith(
          people: const [ava],
          calendarSources: [kFamily.copyWith(personId: ava.id), kSchool],
        ),
        overrides: [
          calendarEventsProvider.overrideWithValue(merged(withShared)),
        ],
      );
      await tester.tap(find.text(layout));
      await tester.pumpAndSettle();
      expect(find.text('Ava'), findsOneWidget);
      expect(find.textContaining('Recital'), findsWidgets);
    });
  }

  testLayouts('calendar event detail sheet', (tester, canvas) async {
    await pumpCalendar(tester, 'day');
    // The agenda, not the hour grid, which opens at the current hour.
    await tester.scrollUntilVisible(
      find.text('Dentist — Ava'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Dentist — Ava').first);
    await tester.pumpAndSettle();
    expect(find.text('1200 Main Street, Suite 400'), findsWidgets);
    expect(find.textContaining('Bring the insurance card.'), findsOneWidget);
  });
}
