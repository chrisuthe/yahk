import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/mealie/mealie_plugin.dart';
import 'package:yahk/plugins/yahk_plugin.dart';

class _MemoryConfig extends HubConfigNotifier {
  _MemoryConfig([HubConfig initial = const HubConfig()]) {
    state = initial;
  }

  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

void main() {
  group('MealiePlugin', () {
    test('id and category are correct', () {
      final p = MealiePlugin();
      expect(p.id, 'yahk.mealie');
      expect(p.category, PluginCategory.feature);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor returns configured when URL and token are set', () {
      final p = MealiePlugin();
      expect(
        p.statusFor(const HubConfig(
          mealieUrl: 'https://mealie.example',
          mealieToken: 'tok',
        )),
        PluginConfigStatus.configured,
      );
    });

    test('statusFor returns needsSetup when URL is empty', () {
      final p = MealiePlugin();
      expect(
        p.statusFor(const HubConfig(mealieToken: 'tok')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns needsSetup when token is empty', () {
      final p = MealiePlugin();
      expect(
        p.statusFor(const HubConfig(mealieUrl: 'https://mealie.example')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('buildSettingsHtml emits URL and token inputs', () {
      final p = MealiePlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          mealieUrl: 'https://mealie.example',
          mealieToken: 'tok-value',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.mealie',
      ));
      expect(html, contains('Mealie URL'));
      expect(html, contains('value="https://mealie.example"'));
      expect(html, contains('data-config-path="mealieUrl"'));
      expect(html, contains('Mealie Token'));
      expect(html, contains('type="password"'));
      expect(html, contains('data-config-path="mealieToken"'));
      expect(html, contains('Connected to mealie.example'));
      expect(html, contains('id="mealie-toggle-btn"'));
      expect(
        html,
        contains('id="mealie-conn-body" class="slc-body" style="display:none"'),
      );
    });

    testWidgets(
        'on-device panel collapses when configured and Disconnect clears token',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        mealieUrl: 'https://mealie.example',
        mealieToken: 'tok-value',
      ));
      final plugin = MealiePlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [hubConfigProvider.overrideWith((ref) => config)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (_, ref, _) => plugin.buildSettingsWidget(ref),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Connected to mealie.example'), findsOneWidget);
      expect(find.text('Mealie URL'), findsNothing);

      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Mealie URL'), findsOneWidget);

      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(config.current.mealieUrl, 'https://mealie.example');
      expect(config.current.mealieToken, isEmpty);
      expect(find.text('Mealie URL'), findsOneWidget);
    });

    test('pageScreen is null (module migration deferred)', () {
      final p = MealiePlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
