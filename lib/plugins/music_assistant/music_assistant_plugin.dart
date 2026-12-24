import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../services/music_assistant_service.dart';
import '../../services/service_auth_linker.dart';
import '../framework/connection_status_card.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/select_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

SelectSettingField _defaultPlayer(String? saved, Map<String, String> labels) =>
    SelectSettingField(
      configPath: 'defaultMusicZone',
      label: 'Default Music Zone',
      options: {
        '': 'Automatic',
        ...labels,
        if (saved != null && saved.isNotEmpty && !labels.containsKey(saved))
          saved: '$saved (unavailable)',
      },
      writeOverride: (ref, id) => ref
          .read(hubConfigProvider.notifier)
          .update((c) => c.copyWith(defaultMusicZone: id.isEmpty ? null : id)),
    );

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
    if (config.musicAssistantUrl.isEmpty ||
        config.musicAssistantToken.isEmpty) {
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
    return const _MusicAssistantPanel();
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final linked =
        ctx.config.musicAssistantUrl.isNotEmpty &&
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
    final zoneHtml = _defaultPlayer(
      ctx.config.defaultMusicZone,
      const {},
    ).buildHtml(ctx);
    final link = buildServiceLinkCardHtml(
      idPrefix: 'ma',
      serviceName: 'Music Assistant',
      linked: linked,
      currentUrl: ctx.config.musicAssistantUrl,
      urlConfigPath: 'musicAssistantUrl',
      urlHtml: urlHtml,
      tokenHtml: tokenHtml,
      usernameLabel: 'Username',
      usernameHint: 'admin',
      manualSummary: 'Or paste a Music Assistant token manually',
      supportsDiscover: true,
      supportsLiveStatus: true,
    );
    return '''$link$zoneHtml
<script>
document.addEventListener('DOMContentLoaded', async function () {
  const picker = document.querySelector('select[data-config-path="defaultMusicZone"]');
  try {
    const {players} = await yahk.action('players');
    const selected = picker.value;
    for (const [id, label] of Object.entries(players)) {
      const existing = Array.from(picker.options).find(option => option.value === id);
      if (existing) existing.textContent = label;
      else picker.add(new Option(label, id));
    }
    picker.value = selected;
  } catch (_) {
    // Keep Automatic and the saved option when MA is unavailable.
  }
});
</script>''';
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.get('status', (req) async {
      final music = req.readProvider(musicAssistantServiceProvider);
      await req.respondJson({
        'state': music.isConnected ? 'connected' : 'disconnected',
      });
    });

    router.get('players', (req) async {
      final music = req.readProvider(musicAssistantServiceProvider);
      await req.respondJson({
        'players': MusicDestinations(music.playerStates).labels,
      });
    });

    router.get('discover', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final instances = await linker.discoverMusicAssistant();
      await req.respondJson({
        'instances': [for (final i in instances) i.toJson()],
      });
    });

    router.post('link', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final url = (req.body['url'] as String?) ?? req.config.musicAssistantUrl;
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

class _MusicAssistantPanel extends ConsumerWidget {
  const _MusicAssistantPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(hubConfigProvider);
    final configured = config.musicAssistantUrl.isNotEmpty &&
        config.musicAssistantToken.isNotEmpty;
    final liveConnected = ref.watch(maConnectedProvider).valueOrNull ??
        ref.watch(musicAssistantServiceProvider).isConnected;
    final cardState = !configured
        ? ConnectionCardState.notConfigured
        : (liveConnected
            ? ConnectionCardState.connected
            : ConnectionCardState.disconnected);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConnectionStatusCard(
          state: cardState,
          url: config.musicAssistantUrl,
          fields: [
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
          ],
          onDisconnect: () => ref
              .read(hubConfigProvider.notifier)
              .update((c) => c.copyWith(musicAssistantToken: '')),
        ),
        const SizedBox(height: YahkSpacing.x3),
        _defaultPlayer(
          config.defaultMusicZone,
          ref.watch(musicDestinationsProvider).labels,
        ).buildWidget(ref),
      ],
    );
  }
}
