import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/hub_config.dart';
import '../framework/connection_status_card.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// UniFi Protect integration.
///
/// Owns the `unifiProtectUrl` and `unifiProtectApiKey` HubConfig fields. The
/// Protect module (lib/modules/protect/) owns the screen and the long-lived
/// `ProtectService`; this plugin only handles connection settings.
///
/// Both fields are required — Protect's local Integration API rejects every
/// request without an `X-API-Key`, so a URL alone is not enough to connect.
class ProtectPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.protect';

  @override
  String get name => 'UniFi Protect';

  @override
  IconData get icon => Icons.security;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 41;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.unifiProtectUrl.isEmpty ||
        config.unifiProtectApiKey.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return const _ProtectPanel();
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final configured = statusFor(ctx.config) == PluginConfigStatus.configured;
    final fieldsHtml = const TextSettingField(
          configPath: 'unifiProtectUrl',
          label: 'Protect URL',
          hint: 'https://192.168.1.1',
        ).buildHtml(ctx) +
        const PasswordSettingField(
          configPath: 'unifiProtectApiKey',
          label: 'API key',
          hint: 'Settings → Control Plane → Integrations',
        ).buildHtml(ctx);
    return buildConnectionCardHtml(
      idPrefix: 'protect',
      configured: configured,
      currentUrl: ctx.config.unifiProtectUrl,
      fieldsHtml: fieldsHtml,
    );
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.post('disconnect', (req) async {
      await req.updateConfig((c) => c.copyWith(unifiProtectApiKey: ''));
      await req.respondJson({'status': 'disconnected'});
    });
  }
}

class _ProtectPanel extends ConsumerWidget {
  const _ProtectPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final protectUrl =
        ref.watch(hubConfigProvider.select((c) => c.unifiProtectUrl));
    final protectApiKey =
        ref.watch(hubConfigProvider.select((c) => c.unifiProtectApiKey));
    final configured = protectUrl.isNotEmpty && protectApiKey.isNotEmpty;

    return ConnectionStatusCard(
      state: configured
          ? ConnectionCardState.connected
          : ConnectionCardState.notConfigured,
      url: protectUrl,
      fields: [
        const TextSettingField(
          configPath: 'unifiProtectUrl',
          label: 'Protect URL',
          hint: 'https://192.168.1.1',
        ).buildWidget(ref),
        const PasswordSettingField(
          configPath: 'unifiProtectApiKey',
          label: 'API key',
          hint: 'Settings → Control Plane → Integrations',
        ).buildWidget(ref),
      ],
      onDisconnect: () => ref
          .read(hubConfigProvider.notifier)
          .update((c) => c.copyWith(unifiProtectApiKey: '')),
    );
  }
}
