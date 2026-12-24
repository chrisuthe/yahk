import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/fields/slider_setting_field.dart';
import 'package:yahk/plugins/framework/fields/text_setting_field.dart';
import 'package:yahk/plugins/framework/plugin_sidebar.dart';
import 'package:yahk/plugins/frigate/frigate_plugin.dart';
import 'package:yahk/plugins/mealie/mealie_plugin.dart';
import 'package:yahk/plugins/music_assistant/music_assistant_plugin.dart';
import 'package:yahk/plugins/plugin_registry.dart';
import 'package:yahk/screens/settings/settings_screen.dart';
import 'package:yahk/services/music_assistant_service.dart';

const _seed = HubConfig(
  musicAssistantUrl: 'http://music',
  musicAssistantToken: 'music-token',
  frigateUrl: 'http://camera',
  frigatePassword: 'camera-password',
);

class _Config extends HubConfigNotifier {
  _Config() {
    state = _seed;
  }

  int writes = 0;
  bool delayWrites = false;

  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    writes++;
    if (delayWrites) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    state = updater(state);
  }
}

class _Controls extends MealiePlugin {
  @override
  Widget buildSettingsWidget(WidgetRef ref) => Column(
    children: [
      TextSettingField(
        label: 'URL',
        configPath: 'mealieUrl',
        validate: (s) => s.startsWith('http://') ? null : 'Invalid URL',
      ).buildWidget(ref),
      SliderSettingField(
        label: 'Timeout',
        min: 0,
        max: 300,
        configPath: 'idleTimeoutSeconds',
        writeOverride: (ref, v) => ref
            .read(hubConfigProvider.notifier)
            .update((c) => c.copyWith(idleTimeoutSeconds: v.round())),
      ).buildWidget(ref),
    ],
  );
}

Future<_Config> _open(WidgetTester tester, {bool controls = false}) async {
  final config = _Config();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hubConfigProvider.overrideWith((ref) => config),
        visiblePluginsProvider.overrideWithValue([
          MusicAssistantPlugin(),
          FrigatePlugin(),
          if (controls) _Controls() else MealiePlugin(),
        ]),
        musicAssistantServiceProvider.overrideWith((ref) {
          final service = MusicAssistantService();
          ref.onDispose(service.dispose);
          return service;
        }),
        maAllPlayersProvider.overrideWith((ref) => Stream.value(const {})),
      ],
      child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
    ),
  );
  await tester.pump();
  return config;
}

Future<void> _expandConnection(WidgetTester tester) async {
  await tester.tap(find.text('Connection'));
  await tester.pump();
}

Future<void> _select(WidgetTester tester, String name) async {
  await tester.tap(
    find.descendant(of: find.byType(PluginSidebar), matching: find.text(name)),
  );
  await tester.pump();
}

void main() {
  final fields = find.byType(TextField);
  List<String> values(WidgetTester tester) => tester
      .widgetList<TextField>(fields)
      .map((f) => f.controller!.text)
      .toList();

  testWidgets('sidebar isolates values, focus and password visibility', (
    tester,
  ) async {
    final config = await _open(tester);
    await _expandConnection(tester);
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.showKeyboard(fields.first);
    await _select(tester, 'Frigate');
    expect(values(tester), ['http://camera', '', 'camera-password']);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .focusNode
          .hasFocus,
      isFalse,
    );
    await _select(tester, 'Music Assistant');
    await _expandConnection(tester);
    expect(values(tester), ['http://music', 'music-token']);
    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pump();
    await _select(tester, 'Mealie');
    expect(values(tester), ['', '']);
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    expect(config.writes, 0);
  });

  testWidgets(
    'quick switches retain edits even when saves finish after returning',
    (tester) async {
      final config = await _open(tester);
      await _expandConnection(tester);
      config.delayWrites = true;
      await tester.enterText(fields.first, 'http://new-music');
      await tester.enterText(fields.last, 'new-token');
      expect(config.writes, 0);
      await _select(tester, 'Frigate');
      await tester.enterText(fields.first, 'http://new-camera');
      await tester.enterText(fields.last, 'new-password');
      await _select(tester, 'Music Assistant');
      await _expandConnection(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(
        config.current.toJson(),
        _seed
            .copyWith(
              musicAssistantUrl: 'http://new-music',
              musicAssistantToken: 'new-token',
              frigateUrl: 'http://new-camera',
              frigatePassword: 'new-password',
            )
            .toJson(),
      );
      expect(values(tester), ['http://new-music', 'new-token']);
      expect(config.writes, 4);
    },
  );

  testWidgets('same-panel rebuild keeps selection and normal debounce', (
    tester,
  ) async {
    final config = await _open(tester);
    await _expandConnection(tester);
    await tester.enterText(fields.first, 'http://edited');
    final controller = tester.widget<TextField>(fields.first).controller!;
    controller.selection = const TextSelection.collapsed(offset: 3);
    await config.update((c) => c.copyWith(idleTimeoutSeconds: 10));
    await tester.pump(const Duration(milliseconds: 299));
    expect(config.current.musicAssistantUrl, 'http://music');
    expect(
      tester.widget<TextField>(fields.first).controller!.selection.baseOffset,
      3,
    );
    await tester.pump(const Duration(milliseconds: 1));
    await _select(tester, 'Frigate');
    expect(config.current.musicAssistantUrl, 'http://edited');
    expect(config.writes, 2);
  });

  testWidgets('switch flushes custom slider but not invalid text', (
    tester,
  ) async {
    final config = await _open(tester, controls: true);
    await _select(tester, 'Mealie');
    await tester.enterText(fields.first, 'http://partial');
    await tester.enterText(fields.first, 'bad');
    await tester.pump();
    expect(find.text('Invalid URL'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(15);
    slider.onChanged!(22.7);
    expect(config.writes, 0);
    await _select(tester, 'Music Assistant');
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Invalid URL'), findsNothing);
    expect(config.current.idleTimeoutSeconds, 23);
    expect(config.writes, 1);
  });
}
