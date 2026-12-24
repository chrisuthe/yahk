import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/plugin_router.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/frigate/frigate_plugin.dart';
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
  group('FrigatePlugin', () {
    test('id and category are correct', () {
      final p = FrigatePlugin();
      expect(p.id, 'yahk.frigate');
      expect(p.category, PluginCategory.feature);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor returns needsSetup when URL is empty', () {
      final p = FrigatePlugin();
      expect(
        p.statusFor(const HubConfig()),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns configured when URL is set and no auth is used', () {
      final p = FrigatePlugin();
      expect(
        p.statusFor(const HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
        )),
        PluginConfigStatus.configured,
      );
    });

    test('statusFor returns partial when only username is set', () {
      final p = FrigatePlugin();
      expect(
        p.statusFor(const HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
          frigateUsername: 'admin',
        )),
        PluginConfigStatus.partial,
      );
    });

    test('statusFor returns partial when only password is set', () {
      final p = FrigatePlugin();
      expect(
        p.statusFor(const HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
          frigatePassword: 'secret',
        )),
        PluginConfigStatus.partial,
      );
    });

    test('statusFor returns configured when URL, username, and password are set', () {
      final p = FrigatePlugin();
      expect(
        p.statusFor(const HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
          frigateUsername: 'admin',
          frigatePassword: 'secret',
        )),
        PluginConfigStatus.configured,
      );
    });

    test('buildSettingsHtml emits URL, username, and password inputs', () {
      final p = FrigatePlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
          frigateUsername: 'admin',
          frigatePassword: 'secret-value',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.frigate',
      ));
      expect(html, contains('Frigate URL'));
      expect(html, contains('value="http://192.168.1.5:5000"'));
      expect(html, contains('data-config-path="frigateUrl"'));
      expect(html, contains('Username'));
      expect(html, contains('value="admin"'));
      expect(html, contains('data-config-path="frigateUsername"'));
      expect(html, contains('Password'));
      expect(html, contains('type="password"'));
      expect(html, contains('data-config-path="frigatePassword"'));
      expect(html, contains('Connected to 192.168.1.5:5000'));
      expect(html, contains('id="frigate-toggle-btn"'));
      expect(
        html,
        contains('id="frigate-conn-body" class="slc-body" style="display:none"'),
      );
    });

    test('buildSettingsHtml stays expanded when auth is half-filled', () {
      final p = FrigatePlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          frigateUrl: 'http://192.168.1.5:5000',
          frigateUsername: 'admin',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.frigate',
      ));
      expect(html, contains('Not configured'));
      expect(html, isNot(contains('id="frigate-toggle-btn"')));
    });

    testWidgets(
        'on-device panel collapses with URL-only, stays expanded with half-filled auth, and Disconnect clears all fields',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        frigateUrl: 'http://192.168.1.5:5000',
      ));
      final plugin = FrigatePlugin();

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

      // URL-only is configured and collapsed.
      expect(find.text('Connected to 192.168.1.5:5000'), findsOneWidget);
      expect(find.text('Frigate URL'), findsNothing);

      // Half-filled auth expands.
      await config.update((c) => c.copyWith(frigateUsername: 'admin'));
      await tester.pumpAndSettle();
      expect(find.text('Frigate URL'), findsOneWidget);
      expect(find.text('Connection'), findsNothing);

      // Completing auth collapses again.
      await config.update((c) => c.copyWith(frigatePassword: 'secret'));
      await tester.pumpAndSettle();
      expect(find.text('Connected to 192.168.1.5:5000'), findsOneWidget);

      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(config.current.frigateUrl, isEmpty);
      expect(config.current.frigateUsername, isEmpty);
      expect(config.current.frigatePassword, isEmpty);
    });

    test('POST disconnect clears URL, username, and password', () async {
      final plugin = FrigatePlugin();
      final router = PluginRouter()..register(plugin.id);
      plugin.registerHttpRoutes(router);
      final req = _DisconnectRequest(const HubConfig(
        frigateUrl: 'http://192.168.1.5:5000',
        frigateUsername: 'admin',
        frigatePassword: 'secret',
      ));
      await router.resolve('POST', '/api/plugin/${plugin.id}/disconnect')!(req);
      expect(req.config.frigateUrl, isEmpty);
      expect(req.config.frigateUsername, isEmpty);
      expect(req.config.frigatePassword, isEmpty);
      expect(req.response, {'status': 'disconnected'});
    });

    test('pageScreen is null (Cameras module stays in lib/modules/cameras/)', () {
      final p = FrigatePlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
