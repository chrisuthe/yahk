import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/music_state.dart';
import 'package:yahk/plugins/framework/plugin_router.dart';
import 'package:yahk/services/music_assistant_service.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/music_assistant/music_assistant_plugin.dart';

import '../../portrait/module_support.dart';

const _players = {
  'a': MusicPlayerState(activeZoneName: 'Studio', activeZoneId: 'queue'),
  'b': MusicPlayerState(activeZoneName: 'Studio'),
  'offline': MusicPlayerState(available: false),
};

class _Music extends MusicAssistantService {
  final bool _connected;
  _Music({bool connected = false}) : _connected = connected;

  @override
  bool get isConnected => _connected;

  @override
  Map<String, MusicPlayerState> get playerStates => _players;
}

class _Request extends Fake implements PluginRequest {
  final _Music music;
  Object? response;

  _Request({_Music? music}) : music = music ?? _Music();

  @override
  T readProvider<T>(ProviderListenable<T> provider) {
    expect(provider, musicAssistantServiceProvider);
    return music as T;
  }

  @override
  Future<void> respondJson(Object data) async => response = data;
}

void main() {
  group('MusicAssistantPlugin', () {
    test('id and category are correct', () {
      final p = MusicAssistantPlugin();
      expect(p.id, 'yahk.music_assistant');
      expect(p.category, PluginCategory.feature);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor returns configured when URL, token, and zone are set', () {
      final p = MusicAssistantPlugin();
      expect(
        p.statusFor(
          const HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            musicAssistantToken: 'tok',
            defaultMusicZone: 'media_player.living_room',
          ),
        ),
        PluginConfigStatus.configured,
      );
    });

    test('statusFor returns needsSetup when URL is empty', () {
      final p = MusicAssistantPlugin();
      expect(
        p.statusFor(
          const HubConfig(
            musicAssistantToken: 'tok',
            defaultMusicZone: 'media_player.living_room',
          ),
        ),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns needsSetup when token is empty', () {
      final p = MusicAssistantPlugin();
      expect(
        p.statusFor(
          const HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            defaultMusicZone: 'media_player.living_room',
          ),
        ),
        PluginConfigStatus.needsSetup,
      );
    });

    test('statusFor returns partial when URL+token set but zone is null', () {
      final p = MusicAssistantPlugin();
      expect(
        p.statusFor(
          const HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            musicAssistantToken: 'tok',
          ),
        ),
        PluginConfigStatus.partial,
      );
    });

    test('statusFor returns partial when URL+token set but zone is empty', () {
      final p = MusicAssistantPlugin();
      expect(
        p.statusFor(
          const HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            musicAssistantToken: 'tok',
            defaultMusicZone: '',
          ),
        ),
        PluginConfigStatus.partial,
      );
    });

    test('buildSettingsHtml emits URL, token, and zone inputs', () {
      final p = MusicAssistantPlugin();
      final html = p.buildSettingsHtml(
        const WebContext(
          config: HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            musicAssistantToken: 'tok-value',
            defaultMusicZone: 'media_player.living_room',
          ),
          apiBearerToken: 'auth',
          pluginActionPrefix: '/api/plugin/yahk.music_assistant',
        ),
      );
      expect(html, contains('Music Assistant URL'));
      expect(html, contains('value="http://192.168.1.5:8095"'));
      expect(html, contains('data-config-path="musicAssistantUrl"'));
      expect(html, contains('Music Assistant Token'));
      expect(html, contains('type="password"'));
      expect(html, contains('data-config-path="musicAssistantToken"'));
      expect(html, contains('Default Music Zone'));
      expect(html, contains('value="media_player.living_room"'));
      expect(html, contains('data-config-path="defaultMusicZone"'));
      expect(html, contains('Automatic'));
      expect(html, contains('media_player.living_room (unavailable)'));
      expect(html, contains("yahk.action('players')"));
      expect(html, contains('Connected to 192.168.1.5:8095'));
      expect(html, contains('id="ma-toggle-btn"'));
      expect(
        html,
        contains('id="ma-conn-body" class="slc-body" style="display:none"'),
      );
      expect(html, contains("yahk.action('status')"));
    });

    test('GET status reports live MA connection state', () async {
      final plugin = MusicAssistantPlugin();
      final router = PluginRouter()..register(plugin.id);
      plugin.registerHttpRoutes(router);

      final disconnectedReq = _Request(music: _Music(connected: false));
      addTearDown(disconnectedReq.music.dispose);
      await router.resolve('GET', '/api/plugin/${plugin.id}/status')!(
        disconnectedReq,
      );
      expect(disconnectedReq.response, {'state': 'disconnected'});

      final connectedReq = _Request(music: _Music(connected: true));
      addTearDown(connectedReq.music.dispose);
      await router.resolve('GET', '/api/plugin/${plugin.id}/status')!(
        connectedReq,
      );
      expect(connectedReq.response, {'state': 'connected'});
    });

    testWidgets(
      'on-device panel collapses when configured, reflects live state, keeps Default Music Zone visible, and disconnects',
      (tester) async {
        final music = _Music(connected: true);
        addTearDown(music.dispose);
        await pumpModule(
          tester,
          Consumer(
            builder: (_, ref, _) =>
                MusicAssistantPlugin().buildSettingsWidget(ref),
          ),
          config: const HubConfig(
            musicAssistantUrl: 'http://192.168.1.5:8095',
            musicAssistantToken: 'tok-secret',
          ),
          overrides: [
            musicAssistantServiceProvider.overrideWithValue(music),
            maAllPlayersProvider.overrideWith((ref) => Stream.value(_players)),
            maConnectedProvider.overrideWith((ref) => Stream.value(true)),
          ],
        );
        expect(find.text('Connected to 192.168.1.5:8095'), findsOneWidget);
        expect(find.text('Music Assistant URL'), findsNothing);
        expect(find.text('Default Music Zone'), findsOneWidget);

        await tester.tap(find.text('Connection'));
        await tester.pumpAndSettle();
        expect(find.text('Music Assistant URL'), findsOneWidget);

        final container = ProviderScope.containerOf(
          tester.element(find.text('Disconnect')),
        );
        await tester.tap(find.text('Disconnect'));
        await tester.pumpAndSettle();
        expect(container.read(hubConfigProvider).musicAssistantToken, isEmpty);
        expect(find.text('Music Assistant URL'), findsOneWidget);
      },
    );

    testWidgets('on-device panel shows Disconnected when MA is offline',
        (tester) async {
      final music = _Music(connected: false);
      addTearDown(music.dispose);
      await pumpModule(
        tester,
        Consumer(
          builder: (_, ref, _) =>
              MusicAssistantPlugin().buildSettingsWidget(ref),
        ),
        config: const HubConfig(
          musicAssistantUrl: 'http://192.168.1.5:8095',
          musicAssistantToken: 'tok-secret',
        ),
        overrides: [
          musicAssistantServiceProvider.overrideWithValue(music),
          maAllPlayersProvider.overrideWith((ref) => Stream.value(_players)),
          maConnectedProvider.overrideWith((ref) => Stream.value(false)),
        ],
      );
      expect(find.text('Disconnected — 192.168.1.5:8095'), findsOneWidget);
      expect(find.text('Music Assistant URL'), findsNothing);
    });

    test('portal exposes only available IDs and distinct labels', () async {
      final plugin = MusicAssistantPlugin();
      final router = PluginRouter()..register(plugin.id);
      plugin.registerHttpRoutes(router);
      final request = _Request();
      addTearDown(request.music.dispose);
      await router.resolve('GET', '/api/plugin/${plugin.id}/players')!(request);
      expect(request.response, {
        'players': {'a': 'Studio (a)', 'b': 'Studio (b)'},
      });
    });

    testWidgets(
      'picker preserves offline preference until selection and clears on Automatic',
      (tester) async {
        await pumpModule(
          tester,
          Consumer(
            builder: (_, ref, _) =>
                MusicAssistantPlugin().buildSettingsWidget(ref),
          ),
          config: const HubConfig(defaultMusicZone: 'offline'),
          overrides: [
            maAllPlayersProvider.overrideWith((ref) => Stream.value(_players)),
          ],
        );
        final picker = find.byType(DropdownButton<String>);
        final container = ProviderScope.containerOf(tester.element(picker));
        expect(find.text('offline (unavailable)'), findsOneWidget);
        expect(container.read(hubConfigProvider).defaultMusicZone, 'offline');
        Future<void> choose(String label) async {
          await tester.tap(picker);
          await tester.pumpAndSettle();
          await tester.tap(find.text(label).last);
          await tester.pumpAndSettle();
        }

        await choose('Studio (a)');
        expect(container.read(hubConfigProvider).defaultMusicZone, 'a');
        await choose('Automatic');
        expect(container.read(hubConfigProvider).defaultMusicZone, isNull);
      },
    );

    test('pageScreen is null (Media module migration deferred)', () {
      final p = MusicAssistantPlugin();
      expect(p.pageScreen, isNull);
    });
  });
}
