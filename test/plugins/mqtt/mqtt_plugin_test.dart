import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/plugin_router.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/mqtt/mqtt_plugin.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/services/mqtt_service.dart';

class _MemoryConfig extends HubConfigNotifier {
  _MemoryConfig([HubConfig initial = const HubConfig()]) {
    state = initial;
  }

  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

class _FakeMqttService extends ChangeNotifier implements MqttService {
  MqttStatus _status;
  _FakeMqttService(this._status);

  @override
  MqttStatus get status => _status;

  set status(MqttStatus value) {
    _status = value;
    notifyListeners();
  }

  @override
  bool get isConnected => _status == MqttStatus.connected;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest extends Fake implements PluginRequest {
  HubConfig _config;
  final _FakeMqttService mqtt;
  Object? response;

  _FakeRequest(this._config, this.mqtt);

  @override
  HubConfig get config => _config;

  @override
  T readProvider<T>(ProviderListenable<T> provider) {
    expect(provider, mqttServiceProvider);
    return mqtt as T;
  }

  @override
  Future<void> updateConfig(HubConfig Function(HubConfig) updater) async {
    _config = updater(_config);
  }

  @override
  Future<void> respondJson(Object data) async => response = data;
}

void main() {
  group('MqttPlugin', () {
    test('statusFor returns needsSetup when broker URL is empty', () {
      final p = MqttPlugin();
      expect(p.statusFor(const HubConfig()), PluginConfigStatus.needsSetup);
      expect(
        p.statusFor(const HubConfig(mqttBrokerUrl: 'mqtt://192.168.1.5:1883')),
        PluginConfigStatus.configured,
      );
    });

    testWidgets(
        'on-device panel reflects live connected/connecting/disconnected states and keeps non-connection fields visible',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        mqttBrokerUrl: 'mqtt://broker.local:1883',
        mqttUsername: 'user',
        mqttPassword: 'pw',
        mqttDeviceId: 'yahk_1234',
      ));
      final mqtt = _FakeMqttService(MqttStatus.connected);
      final plugin = MqttPlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          mqttServiceProvider.overrideWith((ref) => mqtt),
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

      // Connected: broker fields collapsed, non-connection fields visible.
      expect(find.text('Connected to broker.local:1883'), findsOneWidget);
      expect(find.text('Broker URL'), findsNothing);
      expect(find.text('Discovery Prefix'), findsOneWidget);
      expect(find.text('Device Name'), findsOneWidget);
      expect(find.text('yahk_1234'), findsOneWidget);

      // Connecting
      mqtt.status = MqttStatus.connecting;
      await tester.pumpAndSettle();
      expect(find.text('Connecting to broker.local:1883…'), findsOneWidget);

      // Disconnected
      mqtt.status = MqttStatus.disconnected;
      await tester.pumpAndSettle();
      expect(find.text('Disconnected — broker.local:1883'), findsOneWidget);

      // Expand and Disconnect clears broker URL, username, password
      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Broker URL'), findsOneWidget);
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();

      expect(config.current.mqttBrokerUrl, isEmpty);
      expect(config.current.mqttUsername, isEmpty);
      expect(config.current.mqttPassword, isEmpty);
      expect(find.text('Broker URL'), findsOneWidget);
    });

    test('buildSettingsHtml collapses broker fields and polls live status', () {
      final p = MqttPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          mqttBrokerUrl: 'mqtt://broker.local:1883',
          mqttUsername: 'user',
          mqttPassword: 'pw',
          mqttDiscoveryPrefix: 'homeassistant',
          mqttDeviceName: 'Kitchen',
          mqttDeviceId: 'yahk_1234',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.mqtt',
      ));
      expect(html, contains('Connected to broker.local:1883'));
      expect(html, contains('id="mqtt-toggle-btn"'));
      expect(html, contains('id="mqtt-disconnect-btn"'));
      expect(
        html,
        contains('id="mqtt-conn-body" class="slc-body" style="display:none"'),
      );
      expect(html, contains("yahk.action('status')"));
      expect(html, contains('data-config-path="mqttBrokerUrl"'));
      expect(html, contains('data-config-path="mqttUsername"'));
      expect(html, contains('data-config-path="mqttPassword"'));
      expect(html, contains('data-config-path="mqttDiscoveryPrefix"'));
      expect(html, contains('data-config-path="mqttDeviceName"'));
      expect(html, contains('yahk_1234'));
    });

    test('GET status returns live MqttStatus and POST disconnect clears broker',
        () async {
      final plugin = MqttPlugin();
      final router = PluginRouter()..register(plugin.id);
      plugin.registerHttpRoutes(router);
      final mqtt = _FakeMqttService(MqttStatus.connecting);
      final req = _FakeRequest(
        const HubConfig(
          mqttBrokerUrl: 'mqtt://broker.local:1883',
          mqttUsername: 'user',
          mqttPassword: 'pw',
        ),
        mqtt,
      );

      await router.resolve('GET', '/api/plugin/${plugin.id}/status')!(req);
      expect(req.response, {'state': 'connecting'});

      mqtt.status = MqttStatus.connected;
      await router.resolve('GET', '/api/plugin/${plugin.id}/status')!(req);
      expect(req.response, {'state': 'connected'});

      await router.resolve('POST', '/api/plugin/${plugin.id}/disconnect')!(req);
      expect(req.config.mqttBrokerUrl, isEmpty);
      expect(req.config.mqttUsername, isEmpty);
      expect(req.config.mqttPassword, isEmpty);
      expect(req.response, {'status': 'disconnected'});
    });
  });
}
