import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/local_api_server.dart';
import 'package:yahk/services/service_auth_linker.dart';
import 'package:yahk/utils/logger.dart';

class _FakeDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _FakeDioAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _MemoryHubConfigNotifier extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig current) updater) async {
    state = updater(state);
  }
}

ResponseBody _jsonResponse(int status, Object body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  group('ServiceAuthLinker — Immich', () {
    test('logs in, mints scoped API key, and logs out temporary session',
        () async {
      final calls = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          calls.add('${opts.method} ${opts.path}');
          if (opts.path.endsWith('/api/auth/login')) {
            expect(opts.data, {'email': 'u@ex.com', 'password': 'pw'});
            return _jsonResponse(201, {'accessToken': 'tmp_jwt'});
          }
          if (opts.path.endsWith('/api/api-keys')) {
            expect(opts.headers['Authorization'], 'Bearer tmp_jwt');
            expect((opts.data as Map)['name'], 'YAHK (entryYAHK)');
            return _jsonResponse(201, {'id': '1', 'secret': 'immich_secret_1'});
          }
          if (opts.path.endsWith('/api/auth/logout')) {
            return _jsonResponse(200, {'successful': true});
          }
          return _jsonResponse(404, {});
        });

      final linker = ServiceAuthLinker(dio: dio);
      final res = await linker.linkImmich(
        rawUrl: '10.0.1.5:2283/',
        email: 'u@ex.com',
        password: 'pw',
        keyName: 'YAHK (entryYAHK)',
      );

      expect(res.url, 'http://10.0.1.5:2283');
      expect(res.token, 'immich_secret_1');
      expect(calls, [
        'POST http://10.0.1.5:2283/api/auth/login',
        'POST http://10.0.1.5:2283/api/api-keys',
        'POST http://10.0.1.5:2283/api/auth/logout',
      ]);
    });

    test('falls back to ["all"] permissions when scoped list returns 400',
        () async {
      var keyAttempts = 0;
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/api/auth/login')) {
            return _jsonResponse(201, {'accessToken': 'tmp_jwt'});
          }
          if (opts.path.endsWith('/api/api-keys')) {
            keyAttempts++;
            if (keyAttempts == 1) {
              return _jsonResponse(400, {'message': 'Invalid permission'});
            }
            expect((opts.data as Map)['permissions'], ['all']);
            return _jsonResponse(201, {'secret': 'immich_all_secret'});
          }
          return _jsonResponse(200, {});
        });

      final linker = ServiceAuthLinker(dio: dio);
      final res = await linker.linkImmich(
        rawUrl: 'https://photos.example.com',
        email: 'u@ex.com',
        password: 'pw',
      );
      expect(res.token, 'immich_all_secret');
      expect(keyAttempts, 2);
    });

    test('surfaces invalid credentials cleanly on 401', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          return _jsonResponse(401, {'message': 'Invalid credentials'});
        });

      final linker = ServiceAuthLinker(dio: dio);
      await expectLater(
        linker.linkImmich(
          rawUrl: 'http://10.0.1.5:2283',
          email: 'u@ex.com',
          password: 'wrong',
        ),
        throwsA(isA<ServiceLinkException>()),
      );
    });
  });

  group('ServiceAuthLinker — Mealie', () {
    test('logs in with form data and mints a long-lived API token', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/api/auth/token')) {
            expect(opts.contentType, Headers.formUrlEncodedContentType);
            return _jsonResponse(200, {'access_token': 'mealie_jwt'});
          }
          if (opts.path.endsWith('/api/users/api-tokens')) {
            expect(opts.headers['Authorization'], 'Bearer mealie_jwt');
            expect(opts.data, {'name': 'YAHK (kitchen)'});
            return _jsonResponse(201, {'token': 'mealie_llat_abc'});
          }
          return _jsonResponse(404, {});
        });

      final linker = ServiceAuthLinker(dio: dio);
      final res = await linker.linkMealie(
        rawUrl: 'https://recipes.example.com/',
        username: 'chef@ex.com',
        password: 'pw',
        tokenName: 'YAHK (kitchen)',
      );
      expect(res.url, 'https://recipes.example.com');
      expect(res.token, 'mealie_llat_abc');
    });
  });

  group('ServiceAuthLinker — Music Assistant', () {
    test('logs a warning when the long-lived upgrade fails', () async {
      Log.clearBuffer();
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/auth/login')) {
            return _jsonResponse(200, {
              'success': true,
              'access_token': 'ma_session_tok',
            });
          }
          return _jsonResponse(403, {'error': 'Admin required'});
        });

      final res = await ServiceAuthLinker(dio: dio).linkMusicAssistant(
        rawUrl: 'http://10.0.1.9:8095',
        username: 'chris',
        password: 'hunter2',
      );
      expect(res.token, 'ma_session_tok');
      final log = Log.recent().join('\n');
      expect(log, contains('[W/Link-MA] Long-lived token upgrade failed (HTTP 403): Admin required'));
      expect(log, isNot(contains('ma_session_tok')));
      expect(log, isNot(contains('hunter2')));
    });

    test('logs in via builtin and upgrades to long-lived token', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/auth/login')) {
            expect((opts.data as Map)['provider_id'], 'builtin');
            return _jsonResponse(200, {
              'success': true,
              'access_token': 'ma_short_tok',
            });
          }
          if (opts.path.endsWith('/api')) {
            expect(opts.headers['Authorization'], 'Bearer ma_short_tok');
            expect((opts.data as Map)['command'], 'auth/token/create');
            return _jsonResponse(200, {'result': 'ma_long_tok'});
          }
          return _jsonResponse(404, {});
        });

      final linker = ServiceAuthLinker(dio: dio);
      final res = await linker.linkMusicAssistant(
        rawUrl: '10.0.1.9:8095',
        username: 'admin',
        password: 'pw',
        tokenName: 'YAHK (entryYAHK)',
      );
      expect(res.url, 'http://10.0.1.9:8095');
      expect(res.token, 'ma_long_tok');
    });

    test('falls back to homeassistant provider when builtin fails', () async {
      final providersTried = <String>[];
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/auth/login')) {
            final pid = (opts.data as Map)['provider_id'] as String;
            providersTried.add(pid);
            if (pid == 'builtin') {
              return _jsonResponse(401, {'success': false, 'error': 'Bad'});
            }
            return _jsonResponse(200, {
              'success': true,
              'access_token': 'ma_ha_tok',
            });
          }
          return _jsonResponse(404, {});
        });

      final linker = ServiceAuthLinker(dio: dio);
      final res = await linker.linkMusicAssistant(
        rawUrl: 'http://10.0.1.9:8095',
        username: 'chris',
        password: 'pw',
      );
      expect(providersTried, ['builtin', 'homeassistant']);
      expect(res.token, 'ma_ha_tok');
    });
  });

  group('Plugin HTTP link & discover routes', () {
    late DisplayModeService displayService;
    late _MemoryHubConfigNotifier configNotifier;
    late ProviderContainer container;
    late LocalApiServer server;
    late int port;
    const testApiKey = 'test-api-key-links';
    const authHeaders = {'Authorization': 'Bearer $testApiKey'};

    Future<HttpClientResponse> get(String path) async {
      final client = HttpClient();
      final req = await client.get('localhost', port, path);
      authHeaders.forEach((k, v) => req.headers.add(k, v));
      return req.close();
    }

    Future<HttpClientResponse> post(String path, Map<String, dynamic> body) async {
      final client = HttpClient();
      final req = await client.post('localhost', port, path);
      req.headers.contentType = ContentType.json;
      authHeaders.forEach((k, v) => req.headers.add(k, v));
      final bytes = utf8.encode(jsonEncode(body));
      req.contentLength = bytes.length;
      req.add(bytes);
      return req.close();
    }

    Future<String> readBody(HttpClientResponse res) =>
        res.transform(utf8.decoder).join();

    setUp(() async {
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          if (opts.path.endsWith('/api/auth/login')) {
            return _jsonResponse(201, {'accessToken': 'immich_tmp'});
          }
          if (opts.path.endsWith('/api/api-keys')) {
            return _jsonResponse(201, {'secret': 'immich_key_99'});
          }
          if (opts.path.endsWith('/api/auth/logout')) {
            return _jsonResponse(200, {});
          }
          if (opts.path.endsWith('/api/auth/token')) {
            return _jsonResponse(200, {'access_token': 'mealie_tmp'});
          }
          if (opts.path.endsWith('/api/users/api-tokens')) {
            return _jsonResponse(201, {'token': 'mealie_tok_99'});
          }
          if (opts.path.endsWith('/auth/login')) {
            return _jsonResponse(200, {'success': true, 'access_token': 'ma_tmp'});
          }
          if (opts.path.endsWith('/api')) {
            return _jsonResponse(200, {'result': 'ma_tok_99'});
          }
          return _jsonResponse(404, {});
        });

      final linker = ServiceAuthLinker(
        dio: dio,
        discoverMaOverride: (_) async => const [
          DiscoveredServiceInstance(
            name: 'Music Assistant',
            url: 'http://10.0.1.9:8095',
            version: '2.8.0',
          ),
        ],
      );

      displayService = DisplayModeService();
      configNotifier = _MemoryHubConfigNotifier();
      configNotifier.state = const HubConfig(
        apiKey: testApiKey,
        mqttDeviceName: 'entryYAHK',
      );
      container = ProviderContainer(overrides: [
        serviceAuthLinkerProvider.overrideWithValue(linker),
      ]);
      server = LocalApiServer(
        displayModeService: displayService,
        configNotifier: configNotifier,
        readProvider: container.read,
      );
      port = await server.start(port: 0);
    });

    tearDown(() async {
      await server.stop();
      container.dispose();
      displayService.dispose();
    });

    test('Immich link + disconnect persists and clears immichApiKey', () async {
      final linkRes = await post('/api/plugin/yahk.immich/link', {
        'url': 'http://10.0.1.5:2283',
        'username': 'u@ex.com',
        'password': 'pw',
      });
      expect(linkRes.statusCode, 200);
      expect(configNotifier.current.immichUrl, 'http://10.0.1.5:2283');
      expect(configNotifier.current.immichApiKey, 'immich_key_99');

      final discRes = await post('/api/plugin/yahk.immich/disconnect', {});
      expect(discRes.statusCode, 200);
      expect(configNotifier.current.immichUrl, 'http://10.0.1.5:2283');
      expect(configNotifier.current.immichApiKey, isEmpty);
    });

    test('Mealie link + disconnect persists and clears mealieToken', () async {
      final linkRes = await post('/api/plugin/yahk.mealie/link', {
        'url': 'http://10.0.1.6:9925',
        'username': 'chef@ex.com',
        'password': 'pw',
      });
      expect(linkRes.statusCode, 200);
      expect(configNotifier.current.mealieUrl, 'http://10.0.1.6:9925');
      expect(configNotifier.current.mealieToken, 'mealie_tok_99');

      final discRes = await post('/api/plugin/yahk.mealie/disconnect', {});
      expect(discRes.statusCode, 200);
      expect(configNotifier.current.mealieToken, isEmpty);
    });

    test('Music Assistant discover + link + disconnect works end-to-end',
        () async {
      final disc = await get('/api/plugin/yahk.music_assistant/discover');
      expect(disc.statusCode, 200);
      final discJson = jsonDecode(await readBody(disc)) as Map<String, dynamic>;
      expect(discJson['instances'], [
        {
          'name': 'Music Assistant',
          'url': 'http://10.0.1.9:8095',
          'version': '2.8.0',
        },
      ]);

      final linkRes = await post('/api/plugin/yahk.music_assistant/link', {
        'url': 'http://10.0.1.9:8095',
        'username': 'admin',
        'password': 'pw',
      });
      expect(linkRes.statusCode, 200);
      expect(configNotifier.current.musicAssistantUrl, 'http://10.0.1.9:8095');
      expect(configNotifier.current.musicAssistantToken, 'ma_tok_99');

      final disconn =
          await post('/api/plugin/yahk.music_assistant/disconnect', {});
      expect(disconn.statusCode, 200);
      expect(configNotifier.current.musicAssistantToken, isEmpty);
    });
  });
}
