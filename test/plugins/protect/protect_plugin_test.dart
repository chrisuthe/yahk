import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/plugin_router.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/protect/protect_plugin.dart';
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

class _DisconnectRequest extends Fake implements PluginRequest {
  HubConfig _config;
  Object? response;

  _DisconnectRequest(this._config);

  @override
  HubConfig get config => _config;

  @override
  Future<void> updateConfig(HubConfig Function(HubConfig) updater) async {
    _config = updater(_config);
  }

  @override
  Future<void> respondJson(Object data) async => response = data;
}

void main() {
  group('ProtectPlugin', () {
    test('id and category are correct', () {
      final p = ProtectPlugin();
      expect(p.id, 'yahk.protect');
      expect(p.category, PluginCategory.feature);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor requires both URL and API key', () {
      final p = ProtectPlugin();
      expect(p.statusFor(const HubConfig()), PluginConfigStatus.needsSetup);
      expect(
        p.statusFor(const HubConfig(unifiProtectUrl: 'https://192.168.1.1')),
        PluginConfigStatus.needsSetup,
      );
      expect(
        p.statusFor(const HubConfig(unifiProtectApiKey: 'secret')),
        PluginConfigStatus.needsSetup,
      );
      expect(
        p.statusFor(const HubConfig(
          unifiProtectUrl: 'https://192.168.1.1',
          unifiProtectApiKey: 'secret',
        )),
        PluginConfigStatus.configured,
      );
    });

    testWidgets('on-device panel expands when unconfigured', (tester) async {
      final config = _MemoryConfig();
      final plugin = ProtectPlugin();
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

      expect(find.text('Protect URL'), findsOneWidget);
      expect(find.text('API key'), findsOneWidget);
      expect(find.text('Connection'), findsNothing);
    });

    testWidgets(
        'on-device panel collapses when configured and Disconnect clears API key',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        unifiProtectUrl: 'https://192.168.1.1',
        unifiProtectApiKey: 'secret-key',
      ));
      final plugin = ProtectPlugin();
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

      expect(find.text('Connected to 192.168.1.1'), findsOneWidget);
      expect(find.text('Protect URL'), findsNothing);

      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Protect URL'), findsOneWidget);
      expect(find.text('API key'), findsOneWidget);

      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(config.current.unifiProtectUrl, 'https://192.168.1.1');
      expect(config.current.unifiProtectApiKey, isEmpty);
    });

    test('buildSettingsHtml collapses when configured and keeps inputs', () {
      final p = ProtectPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          unifiProtectUrl: 'https://192.168.1.1',
          unifiProtectApiKey: 'secret-key',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.protect',
      ));
      expect(html, contains('Connected to 192.168.1.1'));
      expect(html, contains('id="protect-toggle-btn"'));
      expect(html, contains('id="protect-disconnect-btn"'));
      expect(
        html,
        contains('id="protect-conn-body" class="slc-body" style="display:none"'),
      );
      expect(html, contains('data-config-path="unifiProtectUrl"'));
      expect(html, contains('data-config-path="unifiProtectApiKey"'));
    });

    test('POST disconnect clears unifiProtectApiKey while keeping URL',
        () async {
      final plugin = ProtectPlugin();
      final router = PluginRouter()..register(plugin.id);
      plugin.registerHttpRoutes(router);
      final req = _DisconnectRequest(const HubConfig(
        unifiProtectUrl: 'https://192.168.1.1',
        unifiProtectApiKey: 'secret-key',
      ));
      await router.resolve('POST', '/api/plugin/${plugin.id}/disconnect')!(req);
      expect(req.config.unifiProtectUrl, 'https://192.168.1.1');
      expect(req.config.unifiProtectApiKey, isEmpty);
      expect(req.response, {'status': 'disconnected'});
    });
  });
}
