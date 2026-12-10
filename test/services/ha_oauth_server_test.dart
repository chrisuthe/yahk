import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/ha_oauth_service.dart';
import 'package:yahk/services/local_api_server.dart';

class _MemoryHubConfigNotifier extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig current) updater) async {
    state = updater(state);
  }
}

class _StubHaOAuthService extends HaOAuthService {
  String? lastClientName;
  String mintedToken = 'minted_llat_xyz';
  bool failComplete = false;
  bool reachable = true;

  @override
  Future<void> verifyReachable(String rawHaUrl) async {
    HaOAuthService.normalizeHaUrl(rawHaUrl);
    if (!reachable) {
      throw const HaOAuthException('YAHK could not reach Home Assistant.');
    }
  }

  _StubHaOAuthService()
      : super(
          discoverOverride: (_) async => const [
            DiscoveredHaInstance(
              name: 'Home',
              url: 'http://10.0.1.20:8123',
              version: '2026.12.0',
            ),
          ],
        );

  final Map<String, String> _stubPending = {};

  @override
  HaAuthStartResult startAuth({
    required String rawHaUrl,
    required String clientOrigin,
  }) {
    final res = super.startAuth(rawHaUrl: rawHaUrl, clientOrigin: clientOrigin);
    _stubPending[res.state] = res.haUrl;
    return res;
  }

  @override
  Future<HaAuthCompleteResult> completeAuth({
    required String code,
    required String state,
    String clientName = 'YAHK',
  }) async {
    lastClientName = clientName;
    final url = _stubPending.remove(state);
    if (url == null) {
      throw const HaOAuthException('Invalid state');
    }
    if (failComplete) {
      throw const HaOAuthException('Token exchange failed');
    }
    return HaAuthCompleteResult(haUrl: url, longLivedToken: mintedToken);
  }
}

void main() {
  group('Home Assistant OAuth HTTP routes', () {
    late DisplayModeService displayService;
    late _MemoryHubConfigNotifier configNotifier;
    late _StubHaOAuthService oauthService;
    late ProviderContainer container;
    late LocalApiServer server;
    late int port;
    const testApiKey = 'test-api-key-ha';
    const authHeaders = {'Authorization': 'Bearer $testApiKey'};

    Future<HttpClientResponse> get(String path,
        {Map<String, String>? headers}) async {
      final client = HttpClient();
      final req = await client.get('localhost', port, path);
      headers?.forEach((k, v) => req.headers.add(k, v));
      return req.close();
    }

    Future<HttpClientResponse> post(String path,
        {required String body, Map<String, String>? headers}) async {
      final client = HttpClient();
      final req = await client.post('localhost', port, path);
      req.headers.contentType = ContentType.json;
      headers?.forEach((k, v) => req.headers.add(k, v));
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);
      return req.close();
    }

    Future<String> readBody(HttpClientResponse res) =>
        res.transform(utf8.decoder).join();

    setUp(() async {
      displayService = DisplayModeService();
      configNotifier = _MemoryHubConfigNotifier();
      configNotifier.state = const HubConfig(
        apiKey: testApiKey,
        mqttDeviceName: 'entryYAHK',
      );
      oauthService = _StubHaOAuthService();
      container = ProviderContainer(overrides: [
        haOAuthServiceProvider.overrideWithValue(oauthService),
      ]);
      server = LocalApiServer(
        displayModeService: displayService,
        configNotifier: configNotifier,
        haOAuthService: oauthService,
        readProvider: container.read,
      );
      port = await server.start(port: 0);
    });

    tearDown(() async {
      await server.stop();
      container.dispose();
      displayService.dispose();
    });

    test('GET /api/plugin/yahk.ha/discover returns discovered HA instances',
        () async {
      final res = await get('/api/plugin/yahk.ha/discover', headers: authHeaders);
      expect(res.statusCode, 200);
      final json = jsonDecode(await readBody(res)) as Map<String, dynamic>;
      expect(json['instances'], [
        {
          'name': 'Home',
          'url': 'http://10.0.1.20:8123',
          'version': '2026.12.0',
        },
      ]);
    });

    test('start -> callback links HA and saves haUrl + haToken', () async {
      final startRes = await post(
        '/api/plugin/yahk.ha/oauth/start',
        body: jsonEncode({
          'haUrl': '10.0.1.20:8123',
          'origin': 'http://localhost:$port',
        }),
        headers: authHeaders,
      );
      expect(startRes.statusCode, 200);
      final startJson =
          jsonDecode(await readBody(startRes)) as Map<String, dynamic>;
      final authorizeUri = Uri.parse(startJson['authorizeUrl'] as String);
      final state = authorizeUri.queryParameters['state']!;
      expect(authorizeUri.origin, 'http://10.0.1.20:8123');

      // Callback runs without any session cookie or bearer header — validated
      // solely by the single-use OAuth state nonce.
      final cbRes = await get('/auth/ha/callback?code=ha_code&state=$state');
      expect(cbRes.statusCode, 200);
      final html = await readBody(cbRes);
      expect(html, contains('/?panel=yahk.ha&ha_linked=1'));
      expect(html, contains('window.location.replace'));

      expect(configNotifier.current.haUrl, 'http://10.0.1.20:8123');
      expect(configNotifier.current.haToken, 'minted_llat_xyz');
      expect(oauthService.lastClientName, 'YAHK (entryYAHK)');
    });

    test('POST /api/plugin/yahk.ha/oauth/start rejects invalid URL with 400',
        () async {
      final res = await post(
        '/api/plugin/yahk.ha/oauth/start',
        body: jsonEncode({
          'haUrl': 'javascript:alert(1)',
          'origin': 'http://localhost:$port',
        }),
        headers: authHeaders,
      );
      expect(res.statusCode, 400);
    });

    test('POST /api/plugin/yahk.ha/oauth/start fails fast when HA is unreachable',
        () async {
      oauthService.reachable = false;
      final res = await post(
        '/api/plugin/yahk.ha/oauth/start',
        body: jsonEncode({
          'haUrl': 'http://10.0.1.99:8123',
          'origin': 'http://localhost:$port',
        }),
        headers: authHeaders,
      );
      expect(res.statusCode, 400);
      final body = jsonDecode(await readBody(res)) as Map<String, dynamic>;
      expect(body['error'], contains('could not reach'));
    });

    test('GET /auth/ha/callback surfaces OAuth denial cleanly', () async {
      final res = await get(
        '/auth/ha/callback?error=access_denied&error_description=User+denied',
      );
      expect(res.statusCode, 200);
      final html = await readBody(res);
      expect(html, contains('ha_error='));
      expect(configNotifier.current.haToken, isEmpty);
    });

    test('POST /api/plugin/yahk.ha/disconnect clears haToken but keeps haUrl',
        () async {
      configNotifier.state = configNotifier.current.copyWith(
        haUrl: 'http://10.0.1.20:8123',
        haToken: 'existing_token',
      );
      final res = await post(
        '/api/plugin/yahk.ha/disconnect',
        body: '{}',
        headers: authHeaders,
      );
      expect(res.statusCode, 200);
      expect(configNotifier.current.haUrl, 'http://10.0.1.20:8123');
      expect(configNotifier.current.haToken, isEmpty);
    });
  });
}
