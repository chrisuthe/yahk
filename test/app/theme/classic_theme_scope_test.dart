import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/theme/classic_theme_scope.dart';
import 'package:yahk/app/theme/yahk_colors.dart';
import 'package:yahk/app/theme/yahk_theme.dart';
import 'package:yahk/app/tokens/calendar_tokens.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/screens/home/home_screen.dart';
import 'package:yahk/services/music_assistant_service.dart';
import 'package:yahk/services/timer_service.dart';
import 'package:yahk/services/weather_service.dart';

import '../../portrait/portrait_fixtures.dart';

void main() {
  const red = Color(0xFFFF0000);
  final themed = buildYahkTheme(YahkColors.classic.copyWith(accent: red));

  testWidgets('the scope pins its subtree to Classic', (tester) async {
    late BuildContext outside;
    late BuildContext inside;
    await tester.pumpWidget(MaterialApp(
      theme: themed,
      home: Builder(builder: (c) {
        outside = c;
        return ClassicThemeScope(
          child: Builder(builder: (c) {
            inside = c;
            return const SizedBox.shrink();
          }),
        );
      }),
    ));
    expect(outside.yahkColors.accent, red);
    expect(inside.yahkColors, YahkColors.classic);
    expect(CalendarColors.of(inside), CalendarColors.classic);
  });

  Future<void> pumpHome(WidgetTester tester, ThemeData theme) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        hubConfigProvider
            .overrideWith((ref) => MemoryConfigNotifier(const HubConfig())),
        timerServiceProvider.overrideWith((ref) => TimerService()),
        weatherStateProvider.overrideWith((ref) => const Stream.empty()),
        maAllPlayersProvider.overrideWith((ref) => Stream.value(const {})),
      ],
      // The Scaffold sets the app theme's text defaults, as HubShell's does.
      child: MaterialApp(
          theme: theme, home: const Scaffold(body: HomeScreen())),
    ));
    await tester.pump();
  }

  testWidgets('the pinned scope is a dark theme under Bright', (tester) async {
    late BuildContext inside;
    await tester.pumpWidget(MaterialApp(
      theme: buildYahkTheme(YahkColors.bright),
      home: ClassicThemeScope(
        child: Builder(builder: (c) {
          inside = c;
          return const SizedBox.shrink();
        }),
      ),
    ));
    expect(Theme.of(inside).brightness, Brightness.dark);
  });

  testWidgets('the Home clock is light on the photo under Bright',
      (tester) async {
    await pumpHome(tester, buildYahkTheme(YahkColors.bright));
    final clock = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.style?.fontSize == 76 &&
            w.style?.fontWeight == FontWeight.w400 &&
            w.style?.height == 1.0);
    expect(clock, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: clock, matching: find.byType(RichText)));
    final color = paragraph.text.style!.color!;
    expect(color.computeLuminance(), greaterThan(0.7));
    final classic = Theme.of(tester.element(clock)).textTheme.bodyMedium!;
    expect(color, classic.color);
  });

  testWidgets('HomeScreen builds inside a ClassicThemeScope', (tester) async {
    await pumpHome(tester, themed);
    expect(
      find.descendant(
        of: find.byType(HomeScreen),
        matching: find.byType(ClassicThemeScope),
      ),
      findsOneWidget,
    );
    final homeContext = tester.element(find.byType(HomeScreen));
    expect(homeContext.yahkColors.accent, red);
    final inner = tester.element(find.byType(Stack).first);
    expect(inner.yahkColors, YahkColors.classic);
  });
}
