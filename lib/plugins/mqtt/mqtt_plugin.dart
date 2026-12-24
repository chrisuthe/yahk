import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../services/mqtt_service.dart';
import '../framework/connection_status_card.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// MQTT discovery integration plugin.
///
/// Owns the `mqttBrokerUrl`, `mqttUsername`, `mqttPassword`,
/// `mqttDiscoveryPrefix` and `mqttDeviceName` HubConfig fields, and shows the
/// app-seeded `mqttDeviceId` read-only. The heavy lifting (connecting,
/// publishing discovery + state, handling inbound commands) lives in
/// [MqttService]; this plugin surfaces the connection settings and a live
/// connection-status indicator.
class MqttPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.mqtt';

  @override
  String get name => 'MQTT';

  @override
  IconData get icon => Icons.cast_connected;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 90;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.mqttBrokerUrl.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) => const _MqttPanel();

  @override
  String buildSettingsHtml(WebContext ctx) {
    final broker = const TextSettingField(
      configPath: 'mqttBrokerUrl',
      label: 'Broker URL',
      hint: 'mqtt://192.168.1.x:1883',
    ).buildHtml(ctx);
    final username = const TextSettingField(
      configPath: 'mqttUsername',
      label: 'Username',
      hint: 'Optional',
    ).buildHtml(ctx);
    final password = const PasswordSettingField(
      configPath: 'mqttPassword',
      label: 'Password',
      hint: 'Optional',
    ).buildHtml(ctx);
    final prefix = const TextSettingField(
      configPath: 'mqttDiscoveryPrefix',
      label: 'Discovery Prefix',
      hint: 'homeassistant',
    ).buildHtml(ctx);
    final name = const TextSettingField(
      configPath: 'mqttDeviceName',
      label: 'Device Name',
      hint: _nameHint,
    ).buildHtml(ctx);
    final configured = ctx.config.mqttBrokerUrl.isNotEmpty;
    final connectionCard = buildConnectionCardHtml(
      idPrefix: 'mqtt',
      configured: configured,
      currentUrl: ctx.config.mqttBrokerUrl,
      fieldsHtml: '$broker$username$password',
      supportsLiveStatus: true,
    );
    final deviceId = _escapeHtml(_deviceIdLabel(ctx.config));
    return '''
$connectionCard$prefix$name
<div class="field">
  <label>Device ID</label>
  <div class="hint" style="font-size:13px;color:#e0e0e0">$deviceId</div>
</div>
''';
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.get('status', (req) async {
      final mqtt = req.readProvider(mqttServiceProvider);
      await req.respondJson({'state': mqtt.status.name});
    });

    router.post('disconnect', (req) async {
      await req.updateConfig(
        (c) => c.copyWith(
          mqttBrokerUrl: '',
          mqttUsername: '',
          mqttPassword: '',
        ),
      );
      await req.respondJson({'status': 'disconnected'});
    });
  }
}

const _nameHint = 'Defaults to the hostname, or the tablet model';

// Topics are yahk/<id>/..., so users need it to build HA automations.
String _deviceIdLabel(HubConfig config) => config.mqttDeviceId.isEmpty
    ? 'Assigned when a broker is first configured'
    : config.mqttDeviceId;

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

class _MqttPanel extends ConsumerWidget {
  const _MqttPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final config = ref.watch(hubConfigProvider);
    final status = ref.watch(mqttServiceProvider).status;

    final configured = config.mqttBrokerUrl.isNotEmpty;
    final cardState = !configured
        ? ConnectionCardState.notConfigured
        : switch (status) {
            MqttStatus.connected => ConnectionCardState.connected,
            MqttStatus.connecting => ConnectionCardState.connecting,
            MqttStatus.disconnected => ConnectionCardState.disconnected,
          };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConnectionStatusCard(
          state: cardState,
          url: config.mqttBrokerUrl,
          fields: [
            const TextSettingField(
              configPath: 'mqttBrokerUrl',
              label: 'Broker URL',
              hint: 'mqtt://192.168.1.x:1883',
            ).buildWidget(ref),
            const TextSettingField(
              configPath: 'mqttUsername',
              label: 'Username',
              hint: 'Optional',
            ).buildWidget(ref),
            const PasswordSettingField(
              configPath: 'mqttPassword',
              label: 'Password',
              hint: 'Optional',
            ).buildWidget(ref),
          ],
          onDisconnect: () => ref.read(hubConfigProvider.notifier).update(
                (c) => c.copyWith(
                  mqttBrokerUrl: '',
                  mqttUsername: '',
                  mqttPassword: '',
                ),
              ),
        ),
        const SizedBox(height: YahkSpacing.x3),
        const TextSettingField(
          configPath: 'mqttDiscoveryPrefix',
          label: 'Discovery Prefix',
          hint: 'homeassistant',
        ).buildWidget(ref),
        const TextSettingField(
          configPath: 'mqttDeviceName',
          label: 'Device Name',
          hint: _nameHint,
        ).buildWidget(ref),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Device ID',
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
              const SizedBox(height: 4),
              SelectableText(_deviceIdLabel(config),
                  style: TextStyle(color: c.text)),
            ],
          ),
        ),
      ],
    );
  }
}
