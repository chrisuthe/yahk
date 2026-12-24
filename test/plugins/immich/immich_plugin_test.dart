import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/immich_album.dart';
import 'package:yahk/models/immich_person.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/immich/immich_plugin.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/screens/settings/photo_sources_section.dart';
import 'package:yahk/services/immich_service.dart';

class _EmptyPicker extends Fake implements ImmichService {
  int listAlbumsCalls = 0;
  int listNamedPeopleCalls = 0;
  int fetchPreviewCalls = 0;

  @override
  String get baseUrl => '';

  @override
  Map<String, String> get authHeaders => const {};

  @override
  Future<List<ImmichAlbum>> listAlbums() async {
    listAlbumsCalls++;
    return const [];
  }

  @override
  Future<List<ImmichPerson>> listNamedPeople() async {
    listNamedPeopleCalls++;
    return const [];
  }

  @override
  Future<ImmichPreviewResult> fetchPreview(
    PhotoSourcesConfig config, {
    int limit = 12,
    Map<String, String> albumNames = const {},
    Map<String, String> personNames = const {},
  }) async {
    fetchPreviewCalls++;
    return const ImmichPreviewResult();
  }
}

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
      await tester.pumpAndSettle();

      const label = 'Prefer faces';
      final memories = find.text('On This Day');
      expect(find.textContaining('Unnamed faces count'), findsOneWidget);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(config.current.photoSources.memoriesPreferFaces, isTrue);

      await tester.tap(memories);
      await tester.pumpAndSettle();
      expect(find.text(label), findsNothing);

      await tester.tap(memories);
      await tester.pumpAndSettle();
      final chip = find.widgetWithText(FilterChip, label);
      expect(tester.widget<FilterChip>(chip).selected, isTrue);
    });

    testWidgets(
        'on-device panel hides photo builder and fires no requests when unconfigured',
        (tester) async {
      final config = _MemoryConfig(const HubConfig());
      final fake = _EmptyPicker();
      final plugin = ImmichPlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          immichServiceProvider.overrideWith((ref) => fake),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) => plugin.buildSettingsWidget(ref),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Immich URL'), findsOneWidget);
      expect(find.text('API Key'), findsOneWidget);
      expect(find.text('What do you want to see?'), findsNothing);
      expect(fake.listAlbumsCalls, 0);
      expect(fake.listNamedPeopleCalls, 0);
      expect(fake.fetchPreviewCalls, 0);
    });

    testWidgets(
        'on-device panel collapses connection bar when connected and supports Disconnect',
        (tester) async {
      final config = _MemoryConfig(const HubConfig(
        immichUrl: 'https://immich.example:2283',
        immichApiKey: 'secret-key',
      ));
      final fake = _EmptyPicker();
      final plugin = ImmichPlugin();

      await tester.pumpWidget(ProviderScope(
        overrides: [
          hubConfigProvider.overrideWith((ref) => config),
          immichServiceProvider.overrideWith((ref) => fake),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (context, ref, _) => plugin.buildSettingsWidget(ref),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Connected to immich.example:2283'), findsOneWidget);
      expect(find.text('What do you want to see?'), findsOneWidget);
      expect(find.text('Immich URL'), findsNothing);

      // Expand connection settings.
      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Immich URL'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);

      // Disconnect clears the API key and collapses back to setup inputs.
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(config.current.immichApiKey, isEmpty);
      expect(find.text('What do you want to see?'), findsNothing);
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
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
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
      expect(html, contains('Connected to immich.example'));
      expect(html, contains('id="immich-toggle-btn"'));
      expect(
        html,
        contains('id="immich-conn-body" class="slc-body" style="display:none"'),
      );
    });

    test('buildSettingsHtml gates builder when unlinked and reveals when linked',
        () {
      final p = ImmichPlugin();
      final unlinkedHtml = p.buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.immich',
      ));
      expect(unlinkedHtml, contains('data-config-path="photoSources"'));
      expect(unlinkedHtml, contains('data-no-auto-save'));
      expect(
        unlinkedHtml,
        contains('id="photo-sources-builder" data-linked="0" style="display:none"'),
      );

      final linkedHtml = p.buildSettingsHtml(const WebContext(
        config: HubConfig(
          immichUrl: 'https://immich.example',
          immichApiKey: 'key-value',
        ),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.immich',
      ));
      expect(linkedHtml, contains('id="photo-sources-builder" data-linked="1"'));
      expect(linkedHtml, contains('What do you want to see?'));
      expect(linkedHtml, contains('Previewing your rotation'));
      expect(linkedHtml, contains('On This Day'));
      expect(linkedHtml, contains('Prefer faces'));
      expect(linkedHtml, contains('By Vibe / Scene'));
      expect(linkedHtml, contains('Mix balance'));
      expect(linkedHtml, contains("yahk.action('photo-sources'"));
      expect(linkedHtml, contains("yahk.action('preview'"));
      expect(linkedHtml, contains('/asset-thumb/'));
      expect(linkedHtml, contains('/person-thumb/'));
    });

    test('pageScreen is null (Immich has no PageView screen)', () {
      final p = ImmichPlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
