import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/config/person.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/modules/calendar/calendar_providers.dart';
import 'package:yahk/modules/calendar/models.dart';
import 'package:yahk/modules/lists/lists_providers.dart';
import 'package:yahk/modules/lists/models.dart';
import 'package:yahk/screens/home/home_screen.dart';
import 'package:yahk/screens/timer/timer_screen.dart';
import 'package:yahk/screens/weather/day_detail_screen.dart';
import 'package:yahk/screens/weather/weather_screen.dart';
import 'package:yahk/services/activity_service.dart';
import 'package:yahk/services/home_assistant_service.dart';
import 'package:yahk/services/music_assistant_service.dart';
import 'package:yahk/services/notification_service.dart';
import 'package:yahk/services/timer_service.dart';
import 'package:yahk/services/voice_satellite_bridge.dart';
import 'package:yahk/services/weather_service.dart';
import 'package:yahk/widgets/person_avatar.dart';

import '../modules/calendar/calendar_fixtures.dart';
import '../modules/lists/lists_fixtures.dart';
import 'module_support.dart' show FakeHomeAssistant;
import 'portrait_fixtures.dart';
import 'portrait_harness.dart';

void main() {
  group('Home', () {
    testWidgets('large activity text yields to the player, then to count only',
        (tester) async {
      await useCanvas(tester, kNarrowPortraitCanvas);
      final service = HomeActivities(['Washer', 'Dryer', 'Pump']);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          activityServiceProvider.overrideWith((_) => service),
          hubConfigProvider.overrideWith((_) => MemoryConfigNotifier()),
          weatherStateProvider.overrideWith((_) => const Stream.empty()),
          maAllPlayersProvider.overrideWith((_) => Stream.value(samplePlayers())),
        ],
        child: hostScreen(Builder(builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: const ColoredBox(color: Colors.white, child: HomeScreen()),
        ))),
      ));
      await tester.pump();
      final status = find.byType(ActivityStatus);
      expect(tester.getTopLeft(status).dy,
          greaterThan(tester.getBottomLeft(find.text(longTitle)).dy + 12));
      expect(tester.getSize(status).height, greaterThan(64));
      expect(find.text('+2'), findsOneWidget);
      tester.view.physicalSize = const Size(480, 900);
      await tester.pump();
      expect(find.text('+3'), findsOneWidget);
      await tester.tap(find.text('+3'));
      await tester.pump();
      expect(find.text('Washer'), findsOneWidget);
      tester.view.physicalSize = const Size(480, 460);
      await tester.pump();
      expect(tester.getSize(status), Size.zero);
      await unmount(tester);
    });

    Future<void> pumpHome(
      WidgetTester tester, {
      required bool populated,
      bool use24h = false,
      List<CalendarEvent>? calendar,
      Map<String, List<TodoItem>>? chores,
      List<Person> people = const [],
      List<HaEntity> entities = const [],
      HomeActivities? activities,
    }) async {
      final timers = TimerService();
      if (populated) {
        timers
          ..startTimer(const Duration(hours: 11, minutes: 59, seconds: 59))
          ..startTimer(const Duration(minutes: 45));
      }
      await tester.pumpWidget(ProviderScope(
        overrides: [
          if (activities != null)
            activityServiceProvider.overrideWith((_) => activities),
          hubConfigProvider.overrideWith((ref) {
            var config = calendar == null
                ? HubConfig(use24HourClock: use24h)
                : calendarConfig(use24h: use24h);
            if (chores != null) {
              final c = choreConfig();
              config = config.copyWith(
                  todoChoreGlance: true, todoLists: c.todoLists);
            }
            return MemoryConfigNotifier(config.copyWith(people: people));
          }),
          if (calendar != null)
            calendarEventsProvider.overrideWithValue(merged(calendar)),
          if (chores != null)
            todoListProvider.overrideWith(
                (ref, id) => FakeTodoLists(chores).stream(id)),
          if (entities.isNotEmpty)
            homeAssistantServiceProvider
                .overrideWithValue(FakeHomeAssistant(entities)),
          timerServiceProvider.overrideWith((ref) => timers),
          weatherStateProvider.overrideWith((ref) => populated
              ? Stream.value(sampleWeather('lightning-rainy'))
              : const Stream.empty()),
          maAllPlayersProvider.overrideWith((ref) =>
              Stream.value(populated ? samplePlayers() : const {})),
        ],
        child: hostScreen(HomeScreen(
          dateLabel: populated
              ? '12 years ago today · Wednesday, September 30, 2014'
              : null,
        )),
      ));
      // Past the 3s delay that reveals the photo chevrons.
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
    }

    testLayoutsAndSplitHalves('with weather, timers, a memory label and now playing',
        (tester, canvas) async {
      await pumpHome(tester, populated: true);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen)),
      );
      await container
          .read(hubConfigProvider.notifier)
          .update((c) => c.copyWith(defaultMusicZone: 'Office'));
      await tester.pump();
      expect(find.text('Office'), findsOneWidget);
      final pill = find
          .ancestor(of: find.text(longTitle), matching: find.byType(Row))
          .last;
      await tester.tap(
        find.descendant(of: pill, matching: find.byIcon(Icons.chevron_right)),
      );
      await tester.pump();
      expect(
        container.read(selectedPlayerProvider),
        'Kitchen and Dining Room Speakers',
      );
      expect(container.read(hubConfigProvider).defaultMusicZone, 'Office');
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('with the calendar glance and everything else',
        (tester, canvas) async {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final activities = HomeActivities(['Washer', 'Dryer']);
      await pumpHome(tester, populated: true, activities: activities, calendar: [
        CalendarEvent(
          sourceId: kFamily.id,
          summary: kLongSummary,
          allDay: true,
          start: today,
          end: today.add(const Duration(days: 1)),
        ),
        for (final (i, source) in [kFamily, kSchool].indexed)
          CalendarEvent(
            sourceId: source.id,
            summary: 'Soccer practice $i',
            allDay: false,
            start: DateTime(today.year, today.month, today.day + 1, 15, 30)
                .toUtc(),
            end: DateTime(today.year, today.month, today.day + 1, 17).toUtc(),
          ),
      ]);
      expect(find.text(kLongSummary), findsOneWidget);
      expect(find.text('Soccer practice 1'), findsOneWidget);
      final timer = find.byIcon(Icons.timer);
      final before = tester.getTopLeft(timer);
      if (canvas.height >= 864) {
        expect(find.text('Running'), findsNWidgets(2));
        expect(tester.getBottomLeft(find.byType(ActivityStatus)).dy,
            lessThan(before.dy));
      }
      activities.show([]);
      await tester.pump();
      expect(tester.getTopLeft(timer), before);
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('with the chore glance, the calendar glance and the rest',
        (tester, canvas) async {
      final now = DateTime.now();
      final today = TodoDue.date(now);
      final yesterday = TodoDue.date(DateTime(now.year, now.month, now.day - 1));
      await pumpHome(tester, populated: true, calendar: [
        CalendarEvent(
          sourceId: kFamily.id,
          summary: kLongSummary,
          allDay: true,
          start: DateTime(now.year, now.month, now.day),
          end: DateTime(now.year, now.month, now.day + 1),
        ),
      ], chores: {
        'todo.ava': [
          todo('a1', kLongSummary, due: yesterday),
          todo('a2', 'Make bed', due: today),
        ],
        'todo.ben': [
          todo('b1', 'Trash out', due: today),
          todo('b2', 'Feed the fish', due: today),
        ],
        'todo.groceries': const [],
      });
      expect(find.text('$kLongSummary · late'), findsOneWidget);
      expect(find.text('+1 more'), findsOneWidget);
      expect(find.text(kLongSummary), findsOneWidget);
      await unmount(tester);
    });

    // Three fit between clock and weather in landscape; six always wrap.
    for (final count in [3, 6]) {
      testLayoutsAndSplitHalves('with $count people on the clock panel',
          (tester, canvas) async {
        HaEntity person(String id, String state) => HaEntity(
              entityId: id,
              state: state,
              attributes: const {},
              lastChanged: DateTime(2026),
            );
        const names = ['Ava', 'Ben', 'Cy', 'Di', 'Ed', 'Flo'];
        await pumpHome(tester, populated: true, people: [
          for (final (i, name) in names.take(count).indexed)
            Person(
              id: 'person:$i',
              name: name,
              haPersonEntityId: i < 3 ? 'person.${name.toLowerCase()}' : '',
            ),
        ], entities: [
          person('person.ava', 'home'),
          person('person.ben', 'not_home'),
          person('person.cy', 'Work'),
        ]);
        expect(find.byType(PersonAvatar), findsNWidgets(count));
        expect(find.byKey(const ValueKey('presence-icon')), findsNWidgets(3),
            reason: 'only the first three are linked');
        expect(find.byIcon(Icons.home_rounded), findsOneWidget);
        await unmount(tester);
      });
    }

    testLayoutsAndSplitHalves('with nothing configured', (tester, canvas) async {
      await pumpHome(tester, populated: false, use24h: true);
      expect(find.text('Set a timer'), findsOneWidget);
      expect(find.byType(PersonAvatar), findsNothing);
      await unmount(tester);
    });
  });

  group('Weather', () {
    for (final cond in const [
      'sunny',
      'clear-night',
      'partlycloudy',
      'lightning-rainy',
      'snowy',
      'fog',
    ]) {
      testLayouts('forecast for $cond', (tester, canvas) async {
        await tester.pumpWidget(ProviderScope(
          child: MaterialApp(
            home: WeatherScreen(weather: sampleWeather(cond)),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 120));
        await unmount(tester);
      });
    }

    testLayouts('day detail opened from a forecast card',
        (tester, canvas) async {
      final weather = sampleWeather('pouring');
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(home: WeatherScreen(weather: weather)),
      ));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.text('TODAY'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(DayDetailScreen), findsOneWidget);
      await unmount(tester);
    });

    testLayouts('day detail for a day with no hourly data',
        (tester, canvas) async {
      final weather = sampleWeather('windy');
      await tester.pumpWidget(MaterialApp(
        home: DayDetailScreen(
          day: weather.dailyForecast.last,
          allHours: weather.hourlyForecast,
          use24h: true,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 120));
      await unmount(tester);
    });
  });

  group('Timer', () {
    Future<TimerService> pumpTimers(
      WidgetTester tester,
      List<Duration> durations,
    ) async {
      final notifications = silentNotifications();
      final timers = TimerService()..attachNotificationService(notifications);
      for (final d in durations) {
        timers.startTimer(d);
      }
      await tester.pumpWidget(ProviderScope(
        overrides: [
          notificationServiceProvider.overrideWith((ref) => notifications),
          timerServiceProvider.overrideWith((ref) => timers),
        ],
        child: MaterialApp(
          theme: harnessTheme(),
          home: const Scaffold(),
        ),
      ));
      // The app pushes the Timer as an opaque route over the themed shell.
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => const TimerScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      return timers;
    }

    testLayoutsAndSplitHalves('duration picker', (tester, canvas) async {
      await pumpTimers(tester, const []);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('15 min'), findsOneWidget);
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('one running timer', (tester, canvas) async {
      await pumpTimers(
          tester, const [Duration(hours: 10, minutes: 30, seconds: 15)]);
      expect(find.byType(TimerDisplay), findsOneWidget);
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('five running timers', (tester, canvas) async {
      await pumpTimers(tester, [
        for (var i = 1; i <= 5; i++) Duration(hours: i, minutes: 7 * i),
      ]);
      expect(find.byType(TimerDisplay), findsWidgets);
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('voice timers beside a local one', (tester, canvas) async {
      final timers = await pumpTimers(tester, const [Duration(minutes: 5)]);
      timers
        ..applyRemoteEvent(const VoiceTimerEvent(
          type: 'started',
          id: 'a',
          name: 'Pasta water for the very long Sunday lunch',
          total: Duration(minutes: 12),
          left: Duration(minutes: 12),
        ))
        ..applyRemoteEvent(const VoiceTimerEvent(
          type: 'updated',
          id: 'b',
          name: 'Eggs',
          total: Duration(minutes: 7),
          left: Duration(minutes: 3),
          active: false,
        ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(TimerDisplay), findsNWidgets(3));
      expect(find.text('Eggs'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      await unmount(tester);
    });

    testLayoutsAndSplitHalves('picker reopened over running timers', (tester, canvas) async {
      await pumpTimers(tester, const [Duration(minutes: 5)]);
      await tester.tap(find.byIcon(Icons.add_circle_outline));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Start'), findsOneWidget);
      await unmount(tester);
    });
  });
}
