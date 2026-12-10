import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/hub_config.dart';
import '../../services/service_auth_linker.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// Music Assistant integration.
///
/// Owns the `musicAssistantUrl`, `musicAssistantToken`, and
/// `defaultMusicZone` HubConfig fields. The Cinematic music player lives
/// in the existing `MediaModule` (lib/modules/media/) and is contributed
/// to HubShell's PageView via the legacy module registry. Plugin-
/// contributed pageScreens will be wired up in a separate pass; for now
/// this plugin only handles connection settings.
class MusicAssistantPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.music_assistant';

  @override
  String get name => 'Music Assistant';

  @override
  IconData get icon => Icons.music_note;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 30;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.musicAssistantUrl.isEmpty || config.musicAssistantToken.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    final zone = config.defaultMusicZone;
    if (zone == null || zone.isEmpty) {
      return PluginConfigStatus.partial;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TextSettingField(
          configPath: 'musicAssistantUrl',
          label: 'Music Assistant URL',
          hint: 'http://192.168.1.x:8095',
        ).buildWidget(ref),
        const PasswordSettingField(
          configPath: 'musicAssistantToken',
          label: 'Music Assistant Token',
          hint: 'Paste your MA long-lived token',
        ).buildWidget(ref),
        const TextSettingField(
          configPath: 'defaultMusicZone',
          label: 'Default Music Zone',
          hint: 'media_player.living_room',
        ).buildWidget(ref),
      ],
    );
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final linked = ctx.config.musicAssistantUrl.isNotEmpty &&
        ctx.config.musicAssistantToken.isNotEmpty;
    final urlHtml = const TextSettingField(
      configPath: 'musicAssistantUrl',
      label: 'Music Assistant URL',
      hint: 'http://192.168.1.x:8095',
    ).buildHtml(ctx);
    final tokenHtml = const PasswordSettingField(
      configPath: 'musicAssistantToken',
      label: 'Music Assistant Token',
      hint: 'Paste your MA long-lived token',
    ).buildHtml(ctx);
    final zoneHtml = const TextSettingField(
      configPath: 'defaultMusicZone',
      label: 'Default Music Zone',
      hint: 'media_player.living_room',
    ).buildHtml(ctx);
    return buildServiceLinkCardHtml(
          idPrefix: 'ma',
          serviceName: 'Music Assistant',
          linked: linked,
          urlConfigPath: 'musicAssistantUrl',
          urlHtml: urlHtml,
          tokenHtml: tokenHtml,
          usernameLabel: 'Username',
          usernameHint: 'admin',
          manualSummary: 'Or paste a Music Assistant token manually',
          supportsDiscover: true,
        ) +
        zoneHtml;
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.get('discover', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final instances = await linker.discoverMusicAssistant();
      await req.respondJson({
        'instances': [for (final i in instances) i.toJson()],
      });
    });

    router.post('link', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final url =
          (req.body['url'] as String?) ?? req.config.musicAssistantUrl;
      final username = (req.body['username'] as String?) ?? '';
      final password = (req.body['password'] as String?) ?? '';
      try {
        final result = await linker.linkMusicAssistant(
          rawUrl: url,
          username: username,
          password: password,
          tokenName: yahkDeviceTokenName(req.config),
        );
        await req.updateConfig(
          (c) => c.copyWith(
            musicAssistantUrl: result.url,
            musicAssistantToken: result.token,
          ),
        );
        await req.respondJson({'status': 'linked', 'url': result.url});
      } on ServiceLinkException catch (e) {
        await req.respondError(400, e.message);
      }
    });

    router.post('disconnect', (req) async {
      await req.updateConfig((c) => c.copyWith(musicAssistantToken: ''));
      await req.respondJson({'status': 'disconnected'});
    });
  }
}
