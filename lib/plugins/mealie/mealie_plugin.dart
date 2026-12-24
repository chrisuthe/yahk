import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/hub_config.dart';
import '../../services/service_auth_linker.dart';
import '../framework/connection_status_card.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// Mealie recipe-server integration.
///
/// Owns the `mealieUrl` + `mealieToken` HubConfig fields. The Recipes
/// screen lives in the existing `MealieModule` (lib/modules/mealie/) and
/// is contributed to HubShell's PageView via the legacy module registry.
/// Plugin-contributed pageScreens will be wired up in a separate pass;
/// for now this plugin only handles connection settings.
class MealiePlugin extends YahkPlugin {
  @override
  String get id => 'yahk.mealie';

  @override
  String get name => 'Mealie';

  @override
  IconData get icon => Icons.restaurant_menu;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 50;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.mealieUrl.isEmpty || config.mealieToken.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return const _MealiePanel();
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final linked =
        ctx.config.mealieUrl.isNotEmpty && ctx.config.mealieToken.isNotEmpty;
    final urlHtml = const TextSettingField(
      configPath: 'mealieUrl',
      label: 'Mealie URL',
      hint: 'http://192.168.1.x:9925',
    ).buildHtml(ctx);
    final tokenHtml = const PasswordSettingField(
      configPath: 'mealieToken',
      label: 'Mealie Token',
      hint: 'Paste your Mealie API token',
    ).buildHtml(ctx);
    return buildServiceLinkCardHtml(
      idPrefix: 'mealie',
      serviceName: 'Mealie',
      linked: linked,
      currentUrl: ctx.config.mealieUrl,
      urlConfigPath: 'mealieUrl',
      urlHtml: urlHtml,
      tokenHtml: tokenHtml,
      usernameLabel: 'Username or Email',
      usernameHint: 'you@example.com',
      manualSummary: 'Or paste a Mealie API token manually',
    );
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.post('link', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final url = (req.body['url'] as String?) ?? req.config.mealieUrl;
      final username = (req.body['username'] as String?) ?? '';
      final password = (req.body['password'] as String?) ?? '';
      try {
        final result = await linker.linkMealie(
          rawUrl: url,
          username: username,
          password: password,
          tokenName: yahkDeviceTokenName(req.config),
        );
        await req.updateConfig(
          (c) => c.copyWith(
            mealieUrl: result.url,
            mealieToken: result.token,
          ),
        );
        await req.respondJson({'status': 'linked', 'url': result.url});
      } on ServiceLinkException catch (e) {
        await req.respondError(400, e.message);
      }
    });

    router.post('disconnect', (req) async {
      await req.updateConfig((c) => c.copyWith(mealieToken: ''));
      await req.respondJson({'status': 'disconnected'});
    });
  }
}

class _MealiePanel extends ConsumerWidget {
  const _MealiePanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mealieUrl = ref.watch(hubConfigProvider.select((c) => c.mealieUrl));
    final mealieToken =
        ref.watch(hubConfigProvider.select((c) => c.mealieToken));
    final configured = mealieUrl.isNotEmpty && mealieToken.isNotEmpty;

    return ConnectionStatusCard(
      state: configured
          ? ConnectionCardState.connected
          : ConnectionCardState.notConfigured,
      url: mealieUrl,
      fields: [
        const TextSettingField(
          configPath: 'mealieUrl',
          label: 'Mealie URL',
          hint: 'http://192.168.1.x:9925',
        ).buildWidget(ref),
        const PasswordSettingField(
          configPath: 'mealieToken',
          label: 'Mealie Token',
          hint: 'Paste your Mealie API token',
        ).buildWidget(ref),
      ],
      onDisconnect: () => ref
          .read(hubConfigProvider.notifier)
          .update((c) => c.copyWith(mealieToken: '')),
    );
  }
}
