import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/modules/cameras/doorbell/doorbell_call_controller.dart';
import 'package:yahk/app/current_screen_provider.dart';
import 'package:yahk/app/hub_shell.dart';
import 'package:yahk/app/idle_controller.dart';
import 'package:yahk/app/page_indicator.dart';
import 'package:yahk/app/page_visibility.dart';
import 'package:yahk/app/screen_navigator.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/config/webview_config.dart';
import 'package:yahk/models/yahk_notification.dart';
import 'package:yahk/modules/alarm_clock/alarm_models.dart';
import 'package:yahk/modules/alarm_clock/alarm_service.dart';
import 'package:yahk/modules/alarm_clock/sunrise_controller.dart';
import 'package:yahk/screens/home/home_screen.dart';
import 'package:yahk/services/activity_service.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/music_assistant_service.dart';
import 'package:yahk/services/notification_service.dart';
import 'package:yahk/services/timer_service.dart';
import 'package:yahk/services/voice_assistant_service.dart';
import 'package:yahk/services/voice_satellite_bridge.dart';
import 'package:yahk/services/weather_service.dart';

import '../modules/cameras/doorbell/doorbell_fakes.dart';
import 'portrait_fixtures.dart';
import 'portrait_harness.dart';

const _staticModuleIds = [
  'alarm_clock',
  'media',
  'controls',
  'cameras',
  'protect',
  'mealie',
  'livetv',
];

final _webviews = [
  for (var i = 0; i < 4; i++)
    WebviewConfig(
      id: 'webview:custom:$i',
      url: 'https://example.com/$i',
      name: 'Energy Dashboard $i',
      iconCodePoint: Icons.dashboard.codePoint,
      source: WebviewSource.customUrl,
      order: i,
    ),
];

/// Every module in both trays: eleven tiles, more than one row holds on any
/// of the canvases. Nothing sits in the swipe row, so the PageView is just
/// Home and Settings and no module screen is built.
HubConfig _crowdedConfig({bool swapEdges = false}) => HubConfig(
      setupComplete: true,
      webviews: _webviews,
      modulePlacements: {
        for (final id in [..._staticModuleIds, ..._webviews.map((w) => w.id)])
          id: const ['menu1', 'menu2'],
      },
      topSwipeAction: swapEdges ? 'menu1' : 'menu2',
      bottomSwipeAction: swapEdges ? 'menu2' : 'menu1',
    );

/// The real HubShell over unconfigured services — none of them open a socket
/// without a URL — with Home populated and a voice response on screen.
Future<void> _pumpShell(
  WidgetTester tester, {
  HubConfig? config,
  NotificationService? notifications,
  VoiceAssistantState voice = const VoiceAssistantState(),
  Stream<VoiceAssistantState>? voiceUpdates,
  SunriseController? sunrise,
  List<Override> extra = const [],
}) async {
  final deck = notifications ?? silentNotifications();
  final timers = TimerService()
    ..attachNotificationService(deck)
    ..startTimer(const Duration(hours: 2, minutes: 15));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      hubConfigProvider.overrideWith(
          (ref) => MemoryConfigNotifier(config ?? _crowdedConfig())),
      notificationServiceProvider.overrideWith((ref) => deck),
      timerServiceProvider.overrideWith((ref) => timers),
      weatherStateProvider
          .overrideWith((ref) => Stream.value(sampleWeather())),
      maAllPlayersProvider
          .overrideWith((ref) => Stream.value(samplePlayers())),
      voiceAssistantStateProvider.overrideWith((ref) => voiceUpdates ?? Stream.value(voice)),
      if (sunrise != null)
        sunriseControllerProvider.overrideWith((ref) => sunrise),
      ...extra,
    ],
    // The observer as YahkApp registers it, so pushed routes publish.
    child: Consumer(
      builder: (context, ref, _) => hostScreen(
        const HubShell(),
        navigatorObservers: [ref.watch(pageRouteObserverProvider)],
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _swipeFromEdge(
  WidgetTester tester,
  Size canvas, {
  required bool top,
}) async {
  await tester.flingFrom(
    Offset(canvas.width / 2, top ? 20 : canvas.height - 20),
    Offset(0, top ? 200 : -200),
    1500,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

class _Alarm extends AlarmService {
  @override
  Alarm? firedAlarm;

  void ring(bool ringing) {
    firedAlarm = ringing ? const Alarm(id: 'alarm', time: '08:00') : null;
    notifyListeners();
  }
}

void main() {
  for (final canvas in kLayoutCanvases.values) {
    testWidgets('Home promotes activities and closes overflow at $canvas',
        (tester) async {
      await useCanvas(tester, canvas);
      const washer = 'Basement washing machine with a very long name';
      final service = HomeActivities([washer, 'Dryer', 'Pump', 'Fan', 'Oven']);
      await _pumpShell(tester, extra: [
        activityServiceProvider.overrideWith((_) => service),
      ]);
      final container = ProviderScope.containerOf(tester.element(find.byType(HubShell)));
      final status = find.byType(ActivityStatus);
      final hide = find.bySemanticsLabel('Hide $washer for this cycle');
      expect(tester.getTopLeft(status), const Offset(24, 136));
      expect(tester.getSize(status).height, 64);
      expect(tester.getSize(hide).shortestSide, greaterThanOrEqualTo(48));
      expect(tester.widget<Text>(find.text(washer)).overflow, TextOverflow.ellipsis);
      expect(find.text('Running'), findsNWidgets(2));
      expect(find.text('+3'), findsOneWidget);
      await tester.tap(hide);
      await tester.pump();
      expect(find.text(washer), findsNothing);
      expect(find.text('Pump'), findsOneWidget);
      await tester.tap(find.text('+2'));
      await tester.pump();
      final list = find.descendant(of: status, matching: find.byType(ListView));
      expect(tester.getBottomLeft(list).dy, lessThan(canvas.height / 2 - 28));
      final oven = find.bySemanticsLabel('Hide Oven for this cycle');
      await tester.ensureVisible(oven);
      await tester.pump();
      await tester.tap(oven);
      await tester.pump();
      expect(find.text('Oven'), findsNothing);
      await tester.tapAt(canvas.center(Offset.zero));
      await tester.pump();
      expect(find.text('+1'), findsOneWidget);
      await tester.tap(find.text('Dryer'));
      await tester.pump();
      expect(list, findsOneWidget);
      container.read(idleControllerProvider).onTimeout!();
      await tester.pump();
      expect(list, findsNothing);
      expect(container.read(notificationServiceProvider).hasActive, isFalse);
      await unmount(tester);
    });
  }

  testWidgets('Home activities stay hidden until voice feedback fades out',
      (tester) async {
    await useCanvas(tester, kLandscapeCanvas);
    final voice = StreamController<VoiceAssistantState>();
    addTearDown(voice.close);
    await _pumpShell(tester, voiceUpdates: voice.stream, extra: [
      activityServiceProvider.overrideWith((_) => HomeActivities(['Washer'])),
    ]);
    expect(find.text('Washer'), findsOneWidget);
    voice.add(const VoiceAssistantState(state: VoiceState.listening));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Washer'), findsNothing);
    voice.add(const VoiceAssistantState());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Washer'), findsNothing);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Washer'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Home activities yield to menus, timer cards, alarms, night and paging',
      (tester) async {
    await useCanvas(tester, kLandscapeCanvas);
    final alarm = _Alarm();
    final service = HomeActivities(['Washer', 'Dryer', 'Pump']);
    final sunrise = SunriseController();
    await _pumpShell(tester,
        config: _crowdedConfig().copyWith(nightModeSource: 'api'),
        sunrise: sunrise,
        extra: [
          activityServiceProvider.overrideWith((_) => service),
          alarmServiceProvider.overrideWith((_) => alarm),
        ]);
    final container = ProviderScope.containerOf(tester.element(find.byType(HubShell)));
    final status = find.byType(ActivityStatus, skipOffstage: false);
    await tester.tap(find.text('+1'));
    await tester.pump();
    await _swipeFromEdge(tester, kLandscapeCanvas, top: true);
    expect(status, findsNothing);
    service.show(['Dryer']);
    await tester.tapAt(const Offset(600, 850));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Dryer'), findsOneWidget);
    expect(find.text('Washer'), findsNothing);
    await tester.tap(find.byIcon(Icons.timer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(status, findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(status, findsOneWidget);
    final timers = container.read(timerServiceProvider);
    timers.applyRemoteEvent(const VoiceTimerEvent(
      type: 'finished',
      id: 'tea',
      name: 'Tea',
      total: Duration(minutes: 1),
      left: Duration.zero,
    ));
    await tester.pump();
    expect(status, findsNothing);
    expect(find.byType(Dismissible), findsOneWidget);
    timers.onRingStopped();
    await tester.pump();
    expect(status, findsOneWidget);
    alarm.ring(true);
    await tester.pump();
    expect(status, findsNothing);
    alarm.ring(false);
    final past = DateTime.now().subtract(const Duration(minutes: 1));
    sunrise.run(alarmId: 'a1', start: past, end: past);
    await tester.pump();
    expect(status, findsNothing);
    sunrise.stop();
    final display = container.read(displayModeServiceProvider);
    display.setModeFromApi(DisplayMode.night);
    await tester.pump();
    await tester.pump();
    expect(status, findsNothing);
    display.setModeFromApi(DisplayMode.day);
    await tester.pump();
    await tester.pump();
    expect(status, findsOneWidget);
    await tester.flingFrom(const Offset(140, 168), const Offset(-800, 0), 2000);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(currentPageProvider), 'settings');
    expect(status, findsNothing);
    await unmount(tester);
  });

  testWidgets('Activity updates leave the idle deadline alone; failed hides can retry',
      (tester) async {
    await useCanvas(tester, kLandscapeCanvas);
    final service = HomeActivities(['Washer'])..failSave = true;
    await _pumpShell(tester, extra: [
      activityServiceProvider.overrideWith((_) => service),
    ]);
    final container = ProviderScope.containerOf(tester.element(find.byType(HubShell)));
    final idle = container.read(idleControllerProvider);
    var timeouts = 0;
    idle.onTimeout = () => timeouts++;
    idle.timeoutSeconds = 5;
    await tester.pump(const Duration(seconds: 4));
    service.show(['Washer', 'Dryer']);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(timeouts, 1);
    final hide = find.bySemanticsLabel('Hide Washer for this cycle');
    await tester.tap(hide);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Could not save'), findsOneWidget);
    service.failSave = false;
    await tester.tap(hide);
    await tester.pump();
    expect(hide, findsNothing);
    service.show([]);
    await tester.pump();
    expect(tester.getSize(find.byType(ActivityStatus)), Size.zero);
    await tester.pump(const Duration(seconds: 5));
    expect(timeouts, 2);
    await unmount(tester);
  });

  testLayouts('HubShell tints the photos during a sunrise',
      (tester, canvas) async {
    final sunrise = SunriseController();
    final past = DateTime.now().subtract(const Duration(minutes: 1));
    sunrise.run(alarmId: 'a1', start: past, end: past);
    await _pumpShell(tester, sunrise: sunrise);

    final tint = sunrise.currentColor.withValues(alpha: sunrise.overlayAlpha);
    final layer = find.byWidgetPredicate(
        (w) => w is Container && w.color == tint);
    expect(layer, findsOneWidget);
    expect(tester.getSize(layer), canvas);
    expect(find.byType(HomeScreen), findsOneWidget);
    await unmount(tester);
  });

  testLayouts('HubShell tracks an edge-menu module route',
      (tester, canvas) async {
    await _pumpShell(tester);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(HubShell)));
    expect(container.read(currentPageProvider), 'home');
    await _swipeFromEdge(tester, canvas, top: false);
    await tester.tap(find.text('Controls'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'route:controls');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'home');
    await unmount(tester);
  });

  testLayoutsAndSplitHalves('HubShell tracks the timer pushed from Home',
      (tester, canvas) async {
    await _pumpShell(tester, config: const HubConfig(setupComplete: true));
    final container = ProviderScope.containerOf(
        tester.element(find.byType(HubShell)));
    // Wake the shell so Home's pill can be tapped.
    await tester.tapAt(canvas.center(Offset.zero));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.descendant(
        of: find.byType(HomeScreen), matching: find.byIcon(Icons.timer)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'route:timer');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'home');
    await unmount(tester);
  });

  testLayouts('HubShell shows a screen the navigator asks for',
      (tester, canvas) async {
    await _pumpShell(tester);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(HubShell)));
    // A module open from the tray: the request pops it to reach the page.
    await _swipeFromEdge(tester, canvas, top: false);
    await tester.tap(find.text('Controls'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'route:controls');
    container.read(screenNavigatorProvider).show('settings');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'settings');
    expect(container.read(currentScreenProvider).id, 'settings');
    await unmount(tester);
  });

  testLayouts('HubShell pops a pushed route when a doorbell call opens',
      (tester, canvas) async {
    final rig = FakeDoorbellRig();
    await _pumpShell(tester, extra: [
      doorbellCallProvider.overrideWith((ref) => rig.controller),
    ]);
    final container = ProviderScope.containerOf(
        tester.element(find.byType(HubShell)));
    await _swipeFromEdge(tester, canvas, top: false);
    await tester.tap(find.text('Controls'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(container.read(currentPageProvider), 'route:controls');

    rig.ring();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(container.read(currentPageProvider), isNot('route:controls'));
    expect(find.byKey(const Key('doorbell-talk')).hitTestable(), findsOneWidget);
    rig.controller.hangUp();
    await unmount(tester);
    await tester.pump(const Duration(minutes: 6));
  });

  testLayouts('HubShell on Home with the page indicator',
      (tester, canvas) async {
    await _pumpShell(tester, config: const HubConfig(setupComplete: true));
    await tester.tapAt(canvas.center(Offset.zero));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(PageIndicator), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    await unmount(tester);
  });

  testLayouts('HubShell bottom tray with eleven modules',
      (tester, canvas) async {
    await _pumpShell(tester);
    await _swipeFromEdge(tester, canvas, top: false);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Energy Dashboard 3'), findsOneWidget);
    // Every tile stays on screen where it can be tapped.
    for (final label in ['Settings', 'Energy Dashboard 3']) {
      final rect = tester.getRect(find.text(label));
      expect((Offset.zero & canvas).contains(rect.topLeft), isTrue);
      expect((Offset.zero & canvas).contains(rect.bottomRight), isTrue);
    }
    await unmount(tester);
  });

  testLayouts('HubShell top tray with volume and eleven modules',
      (tester, canvas) async {
    await _pumpShell(tester);
    await _swipeFromEdge(tester, canvas, top: true);
    expect(find.text('Volume'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    final rect = tester.getRect(find.text('Energy Dashboard 3'));
    expect((Offset.zero & canvas).contains(rect.topLeft), isTrue);
    expect((Offset.zero & canvas).contains(rect.bottomRight), isTrue);
    await unmount(tester);
  });

  testLayouts('HubShell trays on swapped edges', (tester, canvas) async {
    await _pumpShell(tester, config: _crowdedConfig(swapEdges: true));
    await _swipeFromEdge(tester, canvas, top: true);
    expect(find.text('Settings'), findsOneWidget);
    // Tapping outside the tray closes it.
    await tester.tapAt(Offset(canvas.width / 2, canvas.height - 10));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Settings'), findsNothing);
    await _swipeFromEdge(tester, canvas, top: false);
    expect(find.text('Volume'), findsOneWidget);
    await unmount(tester);
  });

  testLayoutsAndSplitHalves(
      'HubShell with a toast, a voice response and notifications',
      (tester, canvas) async {
    final deck = silentNotifications()
      ..ingest(sampleNotification(0))
      ..ingest(sampleNotification(1, priority: NotificationPriority.alert));
    await _pumpShell(
      tester,
      config: const HubConfig(setupComplete: true),
      notifications: deck,
      voice: const VoiceAssistantState(
        state: VoiceState.responding,
        responseText: 'The garage door has been open for forty five minutes '
            'and the temperature outside is twenty eight degrees, so I have '
            'closed it and turned the porch light on for you.',
      ),
    );
    // Two cards fill YAHK's half of a split screen and cover the mic toggle,
    // so clear them there first.
    final cramped = canvas.height < 800;
    if (cramped) {
      for (final n in deck.notifications.toList()) {
        deck.dismiss(n.id);
      }
      await tester.pump(const Duration(milliseconds: 400));
    }
    // The mic toggle raises a toast.
    await tester.tap(find.byIcon(Icons.mic));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Microphone muted'), findsOneWidget);
    expect(find.byType(Dismissible), findsNWidgets(cramped ? 0 : 2));
    await unmount(tester);
    // Past the toast's own dismiss timer.
    await tester.pump(const Duration(seconds: 4));
  });
}
