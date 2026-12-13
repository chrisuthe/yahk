import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/immich_album.dart';
import 'package:yahk/models/immich_person.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/immich/immich_plugin.dart';
import 'package:yahk/screens/settings/photo_sources_section.dart';
import 'package:yahk/services/immich_service.dart';

class _EmptyPicker extends Fake implements ImmichService {
  @override
  Future<List<ImmichAlbum>> listAlbums() async => const [];

  @override
  Future<List<ImmichPerson>> listNamedPeople() async => const [];
}

class _MemoryConfig extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

void main() {
  group('ImmichPlugin', () {
    testWidgets('Memories alone saves and retains face preference when hidden',
        (tester) async {
      final config = _MemoryConfig();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          immichServiceProvider.overrideWith((ref) => _EmptyPicker()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PhotoSourcesSection()),
          ),
        ),
      ));
      const label = 'Prefer photos with faces';
      final memories = find.text('Memories ("On This Day")');
      expect(find.textContaining('Unnamed faces count'), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(config.current.photoSources.memoriesPreferFaces, isTrue);
      await tester.tap(memories);
      await tester.pumpAndSettle();
      expect(find.text(label), findsNothing);
      await tester.tap(memories);
      await tester.pumpAndSettle();
      final tile = find.widgetWithText(SwitchListTile, label);
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    });

    test('id and category are correct', () {
      final p = ImmichPlugin();
      expect(p.id, 'yahk.immich');
      expect(p.category, PluginCategory.feature);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor returns configured when URL and API key are set', () {
      final p = ImmichPlugin();
      expect(
        p.statusFor(const HubConfig(
          immichUrl: 'https://immich.example',
          immichApiKey: 'key',
        )),
        PluginConfigStatus.configured,
      );
    });

    test('statusFor returns needsSetup when URL is empty', () {
      final p = ImmichPlugin();
      expect(
        p.statusFor(const HubConfig(immichApiKey: 'key')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns needsSetup when API key is empty', () {
      final p = ImmichPlugin();
      expect(
        p.statusFor(const HubConfig(immichUrl: 'https://immich.example')),
        PluginConfigStatus.needsSetup,
      );
    });

    test('buildSettingsHtml emits URL and API-key inputs', () {
      final p = ImmichPlugin();
      final html = p.buildSettingsHtml(WebContext(
        config: const HubConfig(
          immichUrl: 'https://immich.example',
          immichApiKey: 'key-value',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.immich',
      ));
      expect(html, contains('Immich URL'));
      expect(html, contains('value="https://immich.example"'));
      expect(html, contains('data-config-path="immichUrl"'));
      expect(html, contains('API Key'));
      expect(html, contains('type="password"'));
      expect(html, contains('data-config-path="immichApiKey"'));
    });

    test('buildSettingsHtml renders the photo-source picker', () {
      final p = ImmichPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.immich',
      ));
      // The picker is backed by the photo-sources plugin route...
      expect(html, contains("yahk.action('photo-sources'"));
      // ...and carries the drift-guard marker (opted out of scalar auto-save
      // since the object is saved through the plugin route).
      expect(html, contains('data-config-path="photoSources"'));
      expect(html, contains('data-no-auto-save'));
      expect(html, contains('Photo sources'));
      expect(html, contains('Prefer photos with faces'));
      expect(html, contains('Unnamed faces count'));
      expect(html, contains('state.memoriesPreferFaces = v; commit()'));
    });

    test('pageScreen is null (Immich has no PageView screen)', () {
      final p = ImmichPlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
