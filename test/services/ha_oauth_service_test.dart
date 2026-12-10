import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:yahk/services/ha_oauth_service.dart';

/// Minimal in-memory [WebSocketChannel] backed by two [StreamController]s so
/// tests can script the Home Assistant WebSocket handshake deterministically.
class _FakeWebSocketChannel extends Fake implements WebSocketChannel {
  final StreamController<dynamic> _incoming = StreamController<dynamic>();
  final StreamController<dynamic> _outgoing = StreamController<dynamic>();
  final List<Map<String, dynamic>> sentMessages = [];
  late final _FakeWebSocketSink _sink;

  _FakeWebSocketChannel() {
    _sink = _FakeWebSocketSink(_outgoing, sentMessages);
  }

  void serverSend(Map<String, dynamic> msg) {
    _incoming.add(jsonEncode(msg));
  }

  void serverClose() {
    _incoming.close();
  }

  Stream<dynamic> get outgoingStream => _outgoing.stream;

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;
}

class _FakeWebSocketSink implements WebSocketSink {
  final StreamController<dynamic> _ctrl;
  final List<Map<String, dynamic>> _sent;

  _FakeWebSocketSink(this._ctrl, this._sent);

  @override
  void add(dynamic data) {
    if (data is String) {
      _sent.add(jsonDecode(data) as Map<String, dynamic>);
    }
    _ctrl.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _ctrl.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<dynamic> stream) => _ctrl.addStream(stream);

  @override
  Future<dynamic> close([int? closeCode, String? closeReason]) => _ctrl.close();

  @override
  Future<dynamic> get done => _ctrl.done;
}

/// Fake Dio adapter that intercepts `/auth/token` requests in memory.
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

void main() {
  group('HaOAuthService.normalizeHaUrl', () {
    test('normalizes http/https URLs and strips trailing slashes', () {
      expect(
        HaOAuthService.normalizeHaUrl('http://10.0.1.5:8123/'),
        'http://10.0.1.5:8123',
      );
      expect(
        HaOAuthService.normalizeHaUrl('  https://ha.example.com///  '),
        'https://ha.example.com',
      );
      expect(
        HaOAuthService.normalizeHaUrl('homeassistant.local:8123'),
        'http://homeassistant.local:8123',
      );
    });

    test('rejects empty and non-HTTP schemes', () {
      expect(
        () => HaOAuthService.normalizeHaUrl(''),
        throwsA(isA<HaOAuthException>()),
      );
      expect(
        () => HaOAuthService.normalizeHaUrl('javascript:alert(1)'),
        throwsA(isA<HaOAuthException>()),
      );
      expect(
        () => HaOAuthService.normalizeHaUrl('file:///etc/passwd'),
        throwsA(isA<HaOAuthException>()),
      );
    });
  });

  group('HaOAuthService OAuth2 + LLAT flow', () {
    test('startAuth builds IndieAuth authorize URL with client_id and state', () {
      final service = HaOAuthService();
      final started = service.startAuth(
        rawHaUrl: '10.0.1.20:8123/',
        clientOrigin: 'http://10.0.1.3:8090',
      );

      expect(started.haUrl, 'http://10.0.1.20:8123');
      expect(started.state, hasLength(32));

      final uri = Uri.parse(started.authorizeUrl);
      expect(uri.origin, 'http://10.0.1.20:8123');
      expect(uri.path, '/auth/authorize');
      expect(uri.queryParameters['client_id'], 'http://10.0.1.3:8090/');
      expect(
        uri.queryParameters['redirect_uri'],
        'http://10.0.1.3:8090/auth/ha/callback',
      );
      expect(uri.queryParameters['state'], started.state);
    });

    test('completeAuth exchanges code and mints a 10-year LLAT over WebSocket', () async {
      RequestOptions? capturedTokenReq;
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          capturedTokenReq = opts;
          return ResponseBody.fromString(
            jsonEncode({'access_token': 'short_lived_tok', 'token_type': 'Bearer'}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      Uri? capturedWsUri;
      final fakeWs = _FakeWebSocketChannel();
      fakeWs.outgoingStream.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (msg['type'] == 'auth') {
          expect(msg['access_token'], 'short_lived_tok');
          fakeWs.serverSend({'type': 'auth_ok'});
        } else if (msg['type'] == 'auth/long_lived_access_token') {
          expect(msg['client_name'], 'YAHK (entryYAHK)');
          expect(msg['lifespan'], 3650);
          fakeWs.serverSend({
            'id': msg['id'],
            'type': 'result',
            'success': true,
            'result': 'eyJ.minted_llat_token',
          });
        }
      });

      final service = HaOAuthService(
        dio: dio,
        wsConnect: (uri) {
          capturedWsUri = uri;
          scheduleMicrotask(() => fakeWs.serverSend({'type': 'auth_required'}));
          return fakeWs;
        },
      );

      final started = service.startAuth(
        rawHaUrl: 'https://ha.local:8123',
        clientOrigin: 'http://10.0.1.3:8090',
      );

      final result = await service.completeAuth(
        code: 'auth_code_123',
        state: started.state,
        clientName: 'YAHK (entryYAHK)',
      );

      expect(result.haUrl, 'https://ha.local:8123');
      expect(result.longLivedToken, 'eyJ.minted_llat_token');
      expect(capturedTokenReq?.path, 'https://ha.local:8123/auth/token');
      expect(capturedTokenReq?.data, {
        'grant_type': 'authorization_code',
        'code': 'auth_code_123',
        'client_id': 'http://10.0.1.3:8090/',
      });
      expect(capturedWsUri.toString(), 'wss://ha.local:8123/api/websocket');

      // State is single-use: replaying it must fail.
      await expectLater(
        service.completeAuth(code: 'auth_code_123', state: started.state),
        throwsA(isA<HaOAuthException>()),
      );
    });

    test('completeAuth retries with a unique suffix when client_name exists', () async {
      final dio = Dio()
        ..httpClientAdapter = _FakeDioAdapter((opts) async {
          return ResponseBody.fromString(
            jsonEncode({'access_token': 'short_tok'}),
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });

      final fakeWs = _FakeWebSocketChannel();
      final requestedNames = <String>[];
      fakeWs.outgoingStream.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (msg['type'] == 'auth') {
          fakeWs.serverSend({'type': 'auth_ok'});
        } else if (msg['type'] == 'auth/long_lived_access_token') {
          requestedNames.add(msg['client_name'] as String);
          if (msg['id'] == 1) {
            fakeWs.serverSend({
              'id': 1,
              'type': 'result',
              'success': false,
              'error': {
                'code': 'unknown_error',
                'message': 'Long-lived access token with this name already exists',
              },
            });
          } else {
            fakeWs.serverSend({
              'id': msg['id'],
              'type': 'result',
              'success': true,
              'result': 'minted_after_retry',
            });
          }
        }
      });

      final service = HaOAuthService(
        dio: dio,
        wsConnect: (uri) {
          scheduleMicrotask(() => fakeWs.serverSend({'type': 'auth_required'}));
          return fakeWs;
        },
      );

      final started = service.startAuth(
        rawHaUrl: 'http://10.0.1.20:8123',
        clientOrigin: 'http://10.0.1.3:8090',
      );
      final result = await service.completeAuth(
        code: 'abc',
        state: started.state,
        clientName: 'YAHK',
      );

      expect(result.longLivedToken, 'minted_after_retry');
      expect(requestedNames, hasLength(2));
      expect(requestedNames[0], 'YAHK');
      expect(requestedNames[1], startsWith('YAHK ('));
    });

    test('completeAuth rejects expired state', () async {
      var now = DateTime(2026, 12, 10, 12, 0, 0);
      final service = HaOAuthService(now: () => now);
      final started = service.startAuth(
        rawHaUrl: 'http://10.0.1.20:8123',
        clientOrigin: 'http://10.0.1.3:8090',
      );

      // Advance past the 10-minute TTL.
      now = now.add(const Duration(minutes: 11));

      await expectLater(
        service.completeAuth(code: 'abc', state: started.state),
        throwsA(isA<HaOAuthException>()),
      );
    });

    test('discoverInstances delegates to override cleanly', () async {
      final service = HaOAuthService(
        discoverOverride: (_) async => const [
          DiscoveredHaInstance(
            name: 'Home',
            url: 'http://10.0.1.20:8123',
            version: '2026.12.0',
          ),
        ],
      );
      final list = await service.discoverInstances();
      expect(list, hasLength(1));
      expect(list.first.toJson(), {
        'name': 'Home',
        'url': 'http://10.0.1.20:8123',
        'version': '2026.12.0',
      });
    });
  });
}
