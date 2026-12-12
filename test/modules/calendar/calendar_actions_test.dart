import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/theme/yahk_colors.dart';
import 'package:yahk/app/theme/yahk_theme.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/modules/calendar/calendar_actions.dart';
import 'package:yahk/modules/calendar/calendar_event_editor_sheet.dart';
import 'package:yahk/modules/calendar/models.dart';
import 'package:yahk/services/home_assistant_service.dart';
import 'package:yahk/services/voice_assistant_service.dart';

class _RecordingHa extends HomeAssistantService {
  final List<Map<String, dynamic>> requests = [];
  HaReply nextReply = const HaReply.ok({});

  @override
  Future<HaReply> request(Map<String, dynamic> message) async {
    requests.add(message);
    return nextReply;
  }
}

HaEntity _entity(
  String id, {
  String state = 'idle',
  int? supportedFeatures,
}) =>
    HaEntity(
      entityId: id,
      state: state,
      attributes: {
        'supported_features': ?supportedFeatures,
      },
      lastChanged: DateTime(2026, 12, 11),
    );

void main() {
  const familySource = CalendarSource(
    id: 'ha-family',
    kind: CalendarSourceKind.ha,
    name: 'Family',
    entityId: 'calendar.family',
    color: 0xFF42A5F5,
  );
  const readOnlySource = CalendarSource(
    id: 'ha-holidays',
    kind: CalendarSourceKind.ha,
    name: 'Holidays',
    entityId: 'calendar.holidays',
    color: 0xFF66BB6A,
  );
  const icsSource = CalendarSource(
    id: 'ics-school',
    kind: CalendarSourceKind.ics,
    name: 'School',
    url: 'https://example.com/school.ics',
    color: 0xFFFFA726,
  );

  group('capability detection', () {
    test('detects writable and deletable HA calendars from supported_features',
        () {
      final entities = {
        'calendar.family': _entity('calendar.family', supportedFeatures: 7),
        'calendar.holidays': _entity('calendar.holidays', supportedFeatures: 0),
      };

      expect(canCreateOnSource(familySource, entities), isTrue);
      expect(canDeleteOnSource(familySource, entities), isTrue);
      expect(canCreateOnSource(readOnlySource, entities), isFalse);
      expect(canDeleteOnSource(readOnlySource, entities), isFalse);
      expect(canCreateOnSource(icsSource, entities), isFalse);
      expect(
        writableCalendarSources(
          [familySource, readOnlySource, icsSource],
          entities,
        ),
        [familySource],
      );
    });

    test('activeVoiceSatelliteId checks availability and START_CONVERSATION bit',
        () {
      final ha = _RecordingHa();
      final voice = VoiceAssistantService(
        ha,
        pinnedEntityId: 'assist_satellite.kitchen',
      );
      addTearDown(voice.dispose);

      final supported = _entity(
        'assist_satellite.kitchen',
        state: 'idle',
        supportedFeatures: 5, // ANNOUNCE (1) | START_CONVERSATION (4)
      );
      voice.handleEntityUpdateForTest(supported);
      expect(
        activeVoiceSatelliteId(voice, {'assist_satellite.kitchen': supported}),
        'assist_satellite.kitchen',
      );

      final announceOnly = _entity(
        'assist_satellite.kitchen',
        state: 'idle',
        supportedFeatures: 1,
      );
      expect(
        activeVoiceSatelliteId(
          voice,
          {'assist_satellite.kitchen': announceOnly},
        ),
        isNull,
      );

      final unavailable = _entity(
        'assist_satellite.kitchen',
        state: 'unavailable',
        supportedFeatures: 5,
      );
      expect(
        activeVoiceSatelliteId(
          voice,
          {'assist_satellite.kitchen': unavailable},
        ),
        isNull,
      );
    });
  });

  group('HA calendar service payloads', () {
    test('createHaCalendarEvent sends timed event payload', () async {
      final ha = _RecordingHa();
      final reply = await createHaCalendarEvent(
        ha: ha,
        entityId: 'calendar.family',
        summary: '  Soccer practice  ',
        start: DateTime(2026, 12, 17, 16, 0),
        end: DateTime(2026, 12, 17, 17, 30),
        allDay: false,
        location: 'West Field',
        description: 'Bring shin guards',
      );

      expect(reply.success, isTrue);
      expect(ha.requests, hasLength(1));
      expect(ha.requests.single, {
        'type': 'call_service',
        'domain': 'calendar',
        'service': 'create_event',
        'target': {'entity_id': 'calendar.family'},
        'service_data': {
          'summary': 'Soccer practice',
          'start_date_time': '2026-12-17 16:00:00',
          'end_date_time': '2026-12-17 17:30:00',
          'location': 'West Field',
          'description': 'Bring shin guards',
        },
      });
    });

    test('createHaCalendarEvent sends exclusive end_date for all-day events',
        () async {
      final ha = _RecordingHa();
      final reply = await createHaCalendarEvent(
        ha: ha,
        entityId: 'calendar.family',
        summary: 'School holiday',
        start: DateTime(2026, 12, 24),
        end: DateTime(2026, 12, 24), // same day -> auto-bumped to Dec 25
        allDay: true,
      );

      expect(reply.success, isTrue);
      expect(ha.requests.single['service_data'], {
        'summary': 'School holiday',
        'start_date': '2026-12-24',
        'end_date': '2026-12-25',
      });
    });

    test('createHaCalendarEvent rejects blank summary without calling HA',
        () async {
      final ha = _RecordingHa();
      final reply = await createHaCalendarEvent(
        ha: ha,
        entityId: 'calendar.family',
        summary: '   ',
        start: DateTime(2026, 12, 17, 16, 0),
        end: DateTime(2026, 12, 17, 17, 0),
        allDay: false,
      );

      expect(reply.success, isFalse);
      expect(ha.requests, isEmpty);
    });

    test('deleteHaCalendarEvent sends calendar/event/delete', () async {
      final ha = _RecordingHa();
      final reply = await deleteHaCalendarEvent(
        ha: ha,
        entityId: 'calendar.family',
        uid: 'evt-123',
        recurrenceId: '20261217T160000Z',
      );

      expect(reply.success, isTrue);
      expect(ha.requests.single, {
        'type': 'calendar/event/delete',
        'entity_id': 'calendar.family',
        'uid': 'evt-123',
        'recurrence_id': '20261217T160000Z',
      });
    });

    test('startVoiceCalendarAdd passes date, time, and calendar context',
        () async {
      final ha = _RecordingHa();
      final reply = await startVoiceCalendarAdd(
        ha: ha,
        satelliteEntityId: 'assist_satellite.kitchen',
        writableSources: [familySource],
        prefillDate: DateTime(2026, 12, 17),
        prefillTime: const TimeOfDay(hour: 15, minute: 0),
        preferredSource: familySource,
      );

      expect(reply.success, isTrue);
      final req = ha.requests.single;
      expect(req['domain'], 'assist_satellite');
      expect(req['service'], 'start_conversation');
      expect(req['target'], {'entity_id': 'assist_satellite.kitchen'});
      final data = req['service_data'] as Map<String, dynamic>;
      expect(data['preannounce'], isFalse);
      expect(data['start_message'], contains('Dec 17'));
      expect(data['start_message'], contains('3:00 PM'));
      expect(data['extra_system_prompt'], contains('calendar.family'));
      expect(data['extra_system_prompt'], contains('2026-12-17'));
      expect(data['extra_system_prompt'], contains('15:00'));
    });
  });

  group('CalendarEventEditorSheet', () {
    Widget wrap(Widget child) => MaterialApp(
          theme: buildYahkTheme(YahkColors.classic),
          home: Scaffold(body: child),
        );

    testWidgets('validates title and creates timed event with duration chip',
        (tester) async {
      final ha = _RecordingHa();
      await tester.pumpWidget(
        wrap(
          CalendarEventEditorSheet(
            ha: ha,
            writableSources: const [familySource],
            use24h: false,
            initialDate: DateTime(2026, 12, 17),
            initialTime: const TimeOfDay(hour: 14, minute: 0),
          ),
        ),
      );

      // Empty title shows validation error without calling HA.
      await tester.ensureVisible(find.text('Add event'));
      await tester.tap(find.text('Add event'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a title for this event.'), findsOneWidget);
      expect(ha.requests, isEmpty);

      // Fill title, tap 2h duration chip, and submit.
      await tester.ensureVisible(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, 'Dentist');
      await tester.ensureVisible(find.text('2h'));
      await tester.tap(find.text('2h'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add event'));
      await tester.tap(find.text('Add event'));
      await tester.pumpAndSettle();

      expect(ha.requests, hasLength(1));
      final data = ha.requests.single['service_data'] as Map<String, dynamic>;
      expect(data['summary'], 'Dentist');
      expect(data['start_date_time'], '2026-12-17 14:00:00');
      expect(data['end_date_time'], '2026-12-17 16:00:00');
    });

    testWidgets('Speak it button triggers voice conversation with prefilled slot',
        (tester) async {
      final ha = _RecordingHa();
      var voiceCalled = false;
      await tester.pumpWidget(
        wrap(
          CalendarEventEditorSheet(
            ha: ha,
            writableSources: const [familySource],
            use24h: false,
            initialDate: DateTime(2026, 12, 17),
            initialTime: const TimeOfDay(hour: 16, minute: 0),
            voiceSatelliteId: 'assist_satellite.kitchen',
            onVoiceStarted: () => voiceCalled = true,
          ),
        ),
      );

      await tester.tap(find.text('Speak it'));
      await tester.pumpAndSettle();

      expect(voiceCalled, isTrue);
      expect(ha.requests, hasLength(1));
      expect(ha.requests.single['service'], 'start_conversation');
      expect(
        (ha.requests.single['service_data'] as Map)['extra_system_prompt'],
        contains('16:00'),
      );
    });

    testWidgets('selecting Weekly repeat sends calendar/event/create with rrule',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ha = _RecordingHa();
      await tester.pumpWidget(
        wrap(
          CalendarEventEditorSheet(
            ha: ha,
            writableSources: const [familySource],
            use24h: false,
            initialDate: DateTime(2026, 12, 17),
            initialTime: const TimeOfDay(hour: 9, minute: 0),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField).first, 'Trash day');
      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add event'));
      await tester.tap(find.text('Add event'));
      await tester.pumpAndSettle();

      expect(ha.requests, hasLength(1));
      expect(ha.requests.single['type'], 'calendar/event/create');
      expect(ha.requests.single['entity_id'], 'calendar.family');
      final event = ha.requests.single['event'] as Map<String, dynamic>;
      expect(event['summary'], 'Trash day');
      expect(event['rrule'], 'FREQ=WEEKLY');
      expect(event['dtstart'], '2026-12-17T09:00:00');
      expect(event['dtend'], '2026-12-17T10:00:00');
    });

    testWidgets('edit mode pre-fills event and sends calendar/event/update',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final ha = _RecordingHa();
      final existing = CalendarEvent(
        sourceId: familySource.id,
        uid: 'uid-42',
        recurrenceId: '20261217T140000',
        summary: 'Piano lesson',
        location: 'Music Studio',
        description: 'Bring sheet music',
        allDay: false,
        start: DateTime(2026, 12, 17, 14, 0),
        end: DateTime(2026, 12, 17, 15, 0),
      );

      await tester.pumpWidget(
        wrap(
          CalendarEventEditorSheet(
            ha: ha,
            writableSources: const [familySource],
            use24h: false,
            editingEvent: existing,
          ),
        ),
      );

      expect(find.text('Edit event'), findsOneWidget);
      expect(find.text('Speak it'), findsNothing);
      expect(find.text('This event'), findsOneWidget);
      expect(find.text('This & future'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Piano recital');
      await tester.tap(find.text('This & future'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();

      expect(ha.requests, hasLength(1));
      expect(ha.requests.single['type'], 'calendar/event/update');
      expect(ha.requests.single['uid'], 'uid-42');
      expect(ha.requests.single['recurrence_id'], '20261217T140000');
      expect(ha.requests.single['recurrence_range'], 'THISANDFUTURE');
      final event = ha.requests.single['event'] as Map<String, dynamic>;
      expect(event['summary'], 'Piano recital');
      expect(event['location'], 'Music Studio');
      expect(event['description'], 'Bring sheet music');
    });
  });

  group('update & recurrence actions', () {
    test('canUpdateOnSource checks UPDATE_EVENT bitmask (4)', () {
      expect(
        canUpdateOnSource(familySource, {
          'calendar.family': _entity('calendar.family', supportedFeatures: 7),
        }),
        isTrue,
      );
      expect(
        canUpdateOnSource(familySource, {
          'calendar.family': _entity('calendar.family', supportedFeatures: 3),
        }),
        isFalse,
      );
    });

    test('updateHaCalendarEvent rejects empty uid or summary', () async {
      final ha = _RecordingHa();
      final noUid = await updateHaCalendarEvent(
        ha: ha,
        entityId: 'calendar.family',
        uid: '',
        summary: 'Test',
        start: DateTime(2026, 12, 17, 10, 0),
        end: DateTime(2026, 12, 17, 11, 0),
        allDay: false,
      );
      expect(noUid.success, isFalse);
      expect(ha.requests, isEmpty);
    });
  });
}
