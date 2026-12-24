import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/home_assistant/home_assistant_plugin.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/services/home_assistant_service.dart';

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
  group('HomeAssistantPlugin', () {
    test('id, name, icon, category, order, isCommunity are correct', () {
      final p = HomeAssistantPlugin();
      expect(p.id, 'yahk.ha');
      expect(p.name, 'Home Assistant');
      expect(p.category, PluginCategory.feature);
      expect(p.order, 10);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor returns needsSetup when URL is empty', () {
      final p = HomeAssistantPlugin();
      expect(
        p.statusFor(const HubConfig(haToken: 'tok')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns needsSetup when token is empty', () {
      final p = HomeAssistantPlugin();
      expect(
        p.statusFor(const HubConfig(haUrl: 'http://ha.local:8123')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns partial when URL+token set but no pinned entities',
        () {
      final p = HomeAssistantPlugin();
      expect(
        p.statusFor(const HubConfig(
          haUrl: 'http://ha.local:8123',
          haToken: 'tok',
        )),
        PluginConfigStatus.partial,
      );
    });

    test('statusFor returns configured when URL, token, and pinned set', () {
      final p = HomeAssistantPlugin();
      expect(
        p.statusFor(const HubConfig(
          haUrl: 'http://ha.local:8123',
          haToken: 'tok',
          pinnedEntityIds: ['light.kitchen'],
        )),
        PluginConfigStatus.configured,
      );
    });

    test('buildSettingsHtml emits URL, token, voice satellite, and pinned',
        () {
      final p = HomeAssistantPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          haUrl: 'http://ha.local:8123',
          haToken: 'tok',
          voiceAssistantEntityId: 'assist_satellite.yahk',
          pinnedEntityIds: ['light.kitchen', 'switch.lamp'],
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.ha',
      ));
      // URL field
      expect(html, contains('Home Assistant URL'));
      expect(html, contains('value="http://ha.local:8123"'));
      expect(html, contains('data-config-path="haUrl"'));
      // Token field (password)
      expect(html, contains('Long-Lived Access Token'));
      expect(html, contains('type="password"'));
      expect(html, contains('data-config-path="haToken"'));
      // Voice satellite — searchable HA entity picker (fed by the shared
      // `entities` route filtered to assist_satellite), with the bound
      // free-text input carrying the current value + parity-ledger marker.
      expect(html, contains('Voice Assistant Satellite Entity'));
      expect(html, contains('data-config-path="voiceAssistantEntityId"'));
      expect(html, contains('value="assist_satellite.yahk"'));
      expect(html, contains('id="haep-voiceAssistantEntityId-input"'));
      expect(html, contains('id="haep-voiceAssistantEntityId-search"'));
      expect(html, contains('id="haep-voiceAssistantEntityId-list"'));
      expect(
        html,
        contains('/api/plugin/yahk.ha/entities?domains=assist_satellite'),
      );
      // Pinned entities — interactive picker fed by the plugin's HTTP routes.
      // The list is loaded client-side via yahk.action, so the entity ids
      // are not server-rendered; assert the picker scaffold + route wiring.
      expect(html, contains('Pinned Devices'));
      // Parity-ledger marker (see web_parity_guard_test) on the container.
      expect(html, contains('data-config-path="pinnedEntityIds"'));
      expect(html, contains('id="ha-pinned-list"'));
      expect(html, contains('id="ha-pinned-search"'));
      // Pinned picker filters the shared route to the pinnable domains via the
      // container's data-domains attribute.
      expect(html, contains('data-domains="light,switch'));
      expect(html, contains("yahk.action('entities?domains='"));
      expect(html, contains("yahk.action('pinned'"));
      // Sign-in card: linked state shows Connected to host, collapsed body,
      // live status poll, Re-link, Disconnect, and mDNS discovery scaffold.
      expect(html, contains('Connected to ha.local:8123'));
      expect(html, contains('id="ha-toggle-btn"'));
      expect(
        html,
        contains('id="ha-conn-body" class="ha-body" style="display:none"'),
      );
      expect(html, contains("yahk.action('status')"));
      expect(html, contains('Re-link Home Assistant'));
      expect(html, contains('id="ha-disconnect-btn"'));
      expect(html, contains('id="ha-discover-list"'));
      expect(html, contains('/oauth/start'));
    });

    testWidgets(
        'on-device panel collapses when configured, shows live status, keeps other settings visible, and supports Disconnect',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        haUrl: 'http://ha.local:8123',
        haToken: 'secret-tok',
      ));
      final ha = HomeAssistantService();
      addTearDown(ha.dispose);
      final plugin = HomeAssistantPlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          homeAssistantServiceProvider.overrideWithValue(ha),
          haConnectedProvider.overrideWith((ref) => Stream.value(true)),
        ],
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

      expect(find.text('Connected to ha.local:8123'), findsOneWidget);
      expect(find.text('Home Assistant URL'), findsNothing);
      expect(find.text('Voice Assistant Satellite'), findsOneWidget);
      expect(find.text('Pinned Devices'), findsOneWidget);

      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Home Assistant URL'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);

      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(config.current.haUrl, 'http://ha.local:8123');
      expect(config.current.haToken, isEmpty);
      expect(find.text('Home Assistant URL'), findsOneWidget);
    });

    testWidgets('on-device panel shows Disconnected when HA is offline',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        haUrl: 'http://ha.local:8123',
        haToken: 'secret-tok',
      ));
      final ha = HomeAssistantService();
      addTearDown(ha.dispose);
      final plugin = HomeAssistantPlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          homeAssistantServiceProvider.overrideWithValue(ha),
          haConnectedProvider.overrideWith((ref) => Stream.value(false)),
        ],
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

      expect(find.text('Disconnected — ha.local:8123'), findsOneWidget);
      expect(find.text('Home Assistant URL'), findsNothing);
    });

    test('buildSettingsHtml shows Sign in CTA when not yet linked', () {
      final p = HomeAssistantPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.ha',
      ));
      expect(html, contains('Not linked'));
      expect(html, contains('Sign in to Home Assistant'));
      expect(html, isNot(contains('id="ha-disconnect-btn"')));
    });

    HaEntity entity(String id, String name) => HaEntity(
          entityId: id,
          state: 'on',
          attributes: {'friendly_name': name},
          lastChanged: DateTime(2026),
        );

    test('pickerEntities filters to the given domains, sorted by name', () {
      final result = HomeAssistantPlugin.pickerEntities(
        [
          entity('light.kitchen', 'Kitchen Light'),
          entity('sensor.cpu_temp', 'CPU Temp'), // excluded: not requested
          entity('switch.lamp', 'Desk Lamp'),
          entity('climate.bedroom', 'Bedroom AC'),
          entity('media_player.tv', 'Living Room TV'), // excluded
        ],
        domains: {'light', 'switch', 'climate'},
      );
      // Only requested domains survive, ordered by friendly name.
      expect(result.map((e) => e['name']).toList(),
          ['Bedroom AC', 'Desk Lamp', 'Kitchen Light']);
      expect(result.first, {'id': 'climate.bedroom', 'name': 'Bedroom AC'});
    });

    test('pickerEntities returns every entity when domains is null', () {
      final result = HomeAssistantPlugin.pickerEntities([
        entity('assist_satellite.yahk', 'YAHK Kiosk'),
        entity('binary_sensor.night', 'Night Mode'),
        entity('light.kitchen', 'Kitchen Light'),
      ]);
      // No domain filter: all three, sorted by friendly name.
      expect(result.map((e) => e['id']).toList(), [
        'light.kitchen',
        'binary_sensor.night',
        'assist_satellite.yahk',
      ]);
    });

    test('pageScreen is null (Controls module still owns the screen)', () {
      final p = HomeAssistantPlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
