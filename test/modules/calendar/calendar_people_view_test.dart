import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/theme/yahk_colors.dart';
import 'package:yahk/app/theme/yahk_theme.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/config/person.dart';
import 'package:yahk/modules/calendar/calendar_layout.dart';
import 'package:yahk/modules/calendar/calendar_people_view.dart';
import 'package:yahk/modules/calendar/calendar_widgets.dart';
import 'package:yahk/modules/calendar/models.dart';
import 'package:yahk/services/people.dart';
import 'package:yahk/widgets/person_avatar.dart';

void main() {
  const mom = CalendarSource(
    id: 'ha:calendar.mom',
    kind: CalendarSourceKind.ha,
    entityId: 'calendar.mom',
    name: 'Mom',
    color: 0xFF646CFF,
  );
  const dad = CalendarSource(
    id: 'ha:calendar.dad',
    kind: CalendarSourceKind.ha,
    entityId: 'calendar.dad',
    name: 'Dad',
    color: 0xFF2E7D32,
  );
  const school = CalendarSource(
    id: 'ics:school',
    kind: CalendarSourceKind.ics,
    url: 'https://school.invalid/cal.ics',
    name: 'School',
    color: 0xFFE65100,
  );

  final day = DateTime(2026, 12, 11);
  final now = DateTime(2026, 12, 11, 10, 30);

  Widget wrap(Widget child) => MaterialApp(
        theme: buildYahkTheme(YahkColors.classic),
        home: Scaffold(
          body: SizedBox(width: 1280, height: 720, child: child),
        ),
      );

  group('CalendarView.people layout helpers', () {
    test('config round-trip and day stepping', () {
      expect(CalendarView.fromConfig('people'), CalendarView.people);
      expect(HubConfig.calendarViews, contains('people'));

      final range = visibleRange(CalendarView.people, day);
      expect(range.start, DateTime(2026, 12, 11));
      expect(range.end, DateTime(2026, 12, 12));
      expect(stepAnchor(CalendarView.people, day, 1), DateTime(2026, 12, 12));
      expect(stepAnchor(CalendarView.people, day, -1), DateTime(2026, 12, 10));
    });
  });

  group('CalendarPeopleView', () {
    testWidgets('renders per-person columns, events, and free state',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final events = [
        CalendarEvent(
          sourceId: mom.id,
          uid: 'mom-1',
          summary: 'Dentist appointment',
          location: 'Main St Dental',
          allDay: false,
          start: DateTime(2026, 12, 11, 10, 0),
          end: DateTime(2026, 12, 11, 11, 0),
        ),
        CalendarEvent(
          sourceId: school.id,
          uid: 'school-1',
          summary: 'Spirit Day',
          allDay: true,
          start: DateTime(2026, 12, 11),
          end: DateTime(2026, 12, 12),
        ),
      ];

      String? createdSourceId;
      DateTime? createdDate;

      final ctx = CalendarViewContext(
        sources: {mom.id: mom, dad.id: dad, school.id: school},
        use24h: false,
        now: now,
        writableSourceIds: {mom.id, dad.id},
        onCreateEvent: (date, time, {sourceId}) {
          createdDate = date;
          createdSourceId = sourceId;
        },
      );

      await tester.pumpWidget(
        wrap(
          CalendarPeopleView(
            day: day,
            sources: const [mom, dad, school],
            events: events,
            ctx: ctx,
          ),
        ),
      );

      // Summary sub-bar
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('3 calendars · 2 events'), findsOneWidget);

      // Column headers
      expect(find.text('Mom'), findsOneWidget);
      expect(find.text('Dad'), findsOneWidget);
      expect(find.text('School'), findsOneWidget);

      // Events & empty column
      expect(find.text('Dentist appointment'), findsOneWidget);
      expect(find.text('Main St Dental'), findsOneWidget);
      expect(find.text('NOW'), findsOneWidget);
      expect(find.text('Spirit Day'), findsOneWidget);
      expect(find.text('Free all day'), findsOneWidget);

      // Quick-add button present for Mom & Dad (writable), absent for School (ICS)
      expect(find.byTooltip('Add event to Mom'), findsOneWidget);
      expect(find.byTooltip('Add event to Dad'), findsOneWidget);
      expect(find.byTooltip('Add event to School'), findsNothing);

      // Tapping Mom's quick-add targets Mom's sourceId
      await tester.tap(find.byTooltip('Add event to Mom'));
      await tester.pump();
      expect(createdSourceId, mom.id);
      expect(createdDate, day);
    });

    testWidgets('switches between Cards and Timeline layouts', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final events = [
        CalendarEvent(
          sourceId: mom.id,
          uid: 'mom-1',
          summary: 'Soccer practice',
          allDay: false,
          start: DateTime(2026, 12, 11, 10, 0),
          end: DateTime(2026, 12, 11, 11, 30),
        ),
      ];

      final ctx = CalendarViewContext(
        sources: {mom.id: mom, dad.id: dad},
        use24h: false,
        now: now,
        writableSourceIds: {mom.id},
        onCreateEvent: (_, _, {sourceId}) {},
      );

      await tester.pumpWidget(
        wrap(
          CalendarPeopleView(
            day: day,
            sources: const [mom, dad],
            events: events,
            ctx: ctx,
          ),
        ),
      );

      // Starts in Cards mode
      expect(find.text('Free all day'), findsOneWidget);

      // Tap Timeline toggle
      await tester.tap(find.text('Timeline'));
      await tester.pumpAndSettle();

      // Timeline shows hour gutter labels and hides Cards empty copy
      expect(find.text('Free all day'), findsNothing);
      expect(find.text('9 AM'), findsOneWidget);
      expect(find.textContaining('Soccer practice'), findsOneWidget);
    });

    testWidgets('shows empty state when all calendars are hidden',
        (tester) async {
      final ctx = CalendarViewContext(
        sources: const {},
        use24h: false,
        now: now,
      );

      await tester.pumpWidget(
        wrap(
          CalendarPeopleView(
            day: day,
            sources: const [],
            events: const [],
            ctx: ctx,
          ),
        ),
      );

      expect(find.text('All calendars are hidden'), findsOneWidget);
    });
  });

  group('People columns', () {
    const alex = Person(id: 'person:alex', name: 'Alex', color: 0xFF646CFF);
    const sam = Person(id: 'person:sam', name: 'Sam', color: 0xFF2E7D32);
    const people = {
      'person:alex': PersonView(alex),
      'person:sam': PersonView(sam),
    };
    const alexHome = CalendarSource(
      id: 'ics:alex-home',
      kind: CalendarSourceKind.ics,
      url: 'https://alex.invalid/home.ics',
      name: 'Alex home',
      personId: 'person:alex',
    );
    const alexWork = CalendarSource(
      id: 'ha:calendar.alex_work',
      kind: CalendarSourceKind.ha,
      entityId: 'calendar.alex_work',
      name: 'Alex work',
      color: 0xFF7B1FA2,
      personId: 'person:alex',
    );
    const samCal = CalendarSource(
      id: 'ha:calendar.sam',
      kind: CalendarSourceKind.ha,
      entityId: 'calendar.sam',
      name: 'Sam cal',
      color: 0xFF2E7D32,
      personId: 'person:sam',
    );
    const family = CalendarSource(
      id: 'ha:calendar.family',
      kind: CalendarSourceKind.ha,
      entityId: 'calendar.family',
      name: 'Family',
      color: 0xFFE65100,
    );
    const all = [alexHome, alexWork, samCal, family];

    CalendarEvent timed(CalendarSource s, String uid, String summary,
            {int hour = 14}) =>
        CalendarEvent(
          sourceId: s.id,
          uid: uid,
          summary: summary,
          allDay: false,
          start: DateTime(2026, 12, 11, hour),
          end: DateTime(2026, 12, 11, hour + 1),
        );

    CalendarEvent allDay(CalendarSource s, String uid, String summary) =>
        CalendarEvent(
          sourceId: s.id,
          uid: uid,
          summary: summary,
          allDay: true,
          start: DateTime(2026, 12, 11),
          end: DateTime(2026, 12, 12),
        );

    CalendarViewContext context({
      void Function(String? sourceId)? onCreate,
    }) =>
        CalendarViewContext(
          sources: {for (final s in all) s.id: s},
          use24h: false,
          now: now,
          writableSourceIds: {alexWork.id, samCal.id, family.id},
          onCreateEvent: (_, _, {sourceId}) => onCreate?.call(sourceId),
        );

    Future<void> pumpView(
      WidgetTester tester, {
      List<CalendarSource> sources = all,
      List<CalendarEvent> events = const [],
      PeopleViewLayout layout = PeopleViewLayout.cards,
      CalendarViewContext? ctx,
    }) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(wrap(CalendarPeopleView(
        day: day,
        sources: sources,
        people: people,
        events: events,
        ctx: ctx ?? context(),
        initialLayout: layout,
      )));
    }

    test('one column per person, one per unassigned or unknown-person source',
        () {
      const stray = CalendarSource(
        id: 'ics:stray',
        kind: CalendarSourceKind.ics,
        personId: 'person:removed',
      );
      final columns = peopleColumns([...all, stray], people);
      expect(columns.map((c) => c.person?.name), ['Alex', 'Sam', null, null]);
      expect(columns.first.sources, [alexHome, alexWork]);
      expect(columns[2].sources, [family]);
      expect(columns[3].sources, [stray]);
    });

    testWidgets('a person with two calendars gets one column with their avatar',
        (tester) async {
      String? created;
      await pumpView(
        tester,
        ctx: context(onCreate: (id) => created = id),
        events: [
          timed(alexHome, 'gym', 'Gym', hour: 9),
          timed(alexWork, 'standup', 'Standup', hour: 11),
        ],
      );

      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Sam'), findsOneWidget);
      expect(find.text('Family'), findsOneWidget);
      expect(find.text('Alex home'), findsNothing);
      expect(find.text('Alex work'), findsNothing);
      expect(find.byType(PersonAvatar), findsNWidgets(2));
      expect(find.byType(SourceAvatar), findsOneWidget);
      expect(find.text('2 events'), findsOneWidget);
      expect(find.text('Gym'), findsOneWidget);
      expect(find.text('Standup'), findsOneWidget);

      // Alex's first writable calendar takes the quick-add.
      await tester.tap(find.byTooltip('Add event to Alex'));
      expect(created, alexWork.id);
    });

    testWidgets('cards show a shared event once per person, marked shared',
        (tester) async {
      await pumpView(tester, events: [
        timed(alexWork, 'dinner', 'Dinner out'),
        timed(samCal, 'dinner', 'Dinner out'),
        // Same uid on two of Alex's own calendars: just one event.
        timed(alexHome, 'trip', 'Trip prep', hour: 9),
        timed(alexWork, 'trip', 'Trip prep', hour: 9),
      ]);

      expect(find.text('4 calendars · 2 events'), findsOneWidget);
      expect(find.text('Dinner out'), findsNWidgets(2));
      expect(find.text('With Sam'), findsOneWidget);
      expect(find.text('With Alex'), findsOneWidget);
      expect(find.text('Trip prep'), findsOneWidget);
    });

    testWidgets('timeline draws a shared event once across adjacent people',
        (tester) async {
      await pumpView(tester, layout: PeopleViewLayout.timeline, events: [
        timed(alexWork, 'dinner', 'Dinner out'),
        timed(samCal, 'dinner', 'Dinner out'),
        allDay(alexHome, 'holiday', 'Holiday'),
        allDay(samCal, 'holiday', 'Holiday'),
      ]);

      expect(find.textContaining('Dinner out'), findsOneWidget);
      expect(find.text('Holiday'), findsOneWidget);
      expect(find.byIcon(Icons.group_outlined), findsNothing);

      // The block spans both people's columns.
      final block = tester.getRect(find.textContaining('Dinner out'));
      final alexHeader = tester.getRect(find.text('Alex'));
      final samHeader = tester.getRect(find.text('Sam'));
      expect(block.left, lessThan(samHeader.left));
      expect(block.right, greaterThan(samHeader.left));
      expect(block.left, greaterThan(alexHeader.left - 60));
    });

    testWidgets('timeline marks a shared event whose people are not adjacent',
        (tester) async {
      await pumpView(tester, layout: PeopleViewLayout.timeline, events: [
        timed(alexWork, 'meet', 'Meeting'),
        timed(family, 'meet', 'Meeting'),
      ]);

      expect(find.textContaining('Meeting'), findsNWidgets(2));
      expect(find.byTooltip('With Family'), findsOneWidget);
      expect(find.byTooltip('With Alex'), findsOneWidget);
    });

    testWidgets('hiding sources hides them from their person; all hidden '
        'drops the person', (tester) async {
      final events = [
        timed(alexHome, 'gym', 'Gym', hour: 9),
        timed(alexWork, 'standup', 'Standup', hour: 11),
      ];
      // The screen passes only the visible sources and their events.
      await pumpView(
        tester,
        sources: const [alexHome, samCal, family],
        events: events.where((e) => e.sourceId != alexWork.id).toList(),
      );
      expect(find.text('Alex'), findsOneWidget);
      expect(find.text('Gym'), findsOneWidget);
      expect(find.text('Standup'), findsNothing);
      expect(find.byTooltip('Add event to Alex'), findsNothing);

      await pumpView(tester, sources: const [samCal, family]);
      expect(find.text('Alex'), findsNothing);
      expect(find.text('Sam'), findsOneWidget);
    });
  });
}
