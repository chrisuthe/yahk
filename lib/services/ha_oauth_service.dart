import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:bonsoir/bonsoir.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../utils/logger.dart';

/// A Home Assistant instance discovered via mDNS (`_home-assistant._tcp`).
class DiscoveredHaInstance {
  final String name;
  final String url;
  final String version;

  const DiscoveredHaInstance({
    required this.name,
    required this.url,
    this.version = '',
  });

  Map<String, String> toJson() => {
        'name': name,
        'url': url,
        if (version.isNotEmpty) 'version': version,
      };
}

/// Result returned when starting an OAuth2 authorization flow.
class HaAuthStartResult {
  final String authorizeUrl;
  final String state;
  final String haUrl;

  const HaAuthStartResult({
    required this.authorizeUrl,
    required this.state,
    required this.haUrl,
  });
}

/// Result returned after exchanging the authorization code and minting a
/// Long-Lived Access Token.
class HaAuthCompleteResult {
  final String haUrl;
  final String longLivedToken;

  const HaAuthCompleteResult({
    required this.haUrl,
    required this.longLivedToken,
  });
}

/// User-facing exception thrown when the Home Assistant OAuth flow fails.
class HaOAuthException implements Exception {
  final String message;
  const HaOAuthException(this.message);

  @override
  String toString() => message;
}

class _PendingHaAuth {
  final String haUrl;
  final String clientId;
  final String redirectUri;
  final DateTime createdAt;

  const _PendingHaAuth({
    required this.haUrl,
    required this.clientId,
    required this.redirectUri,
    required this.createdAt,
  });
}

/// Handles Home Assistant LAN discovery (mDNS) and IndieAuth OAuth2 sign-in
/// with automatic Long-Lived Access Token minting.
///
/// Flow:
///   1. [startAuth] generates a single-use CSRF `state` nonce and returns
///      `<haUrl>/auth/authorize?client_id=<origin>/&redirect_uri=<origin>/auth/ha/callback&state=<state>`.
///   2. The user signs in to Home Assistant in their browser and is redirected
///      back to `/auth/ha/callback?code=...&state=...`.
///   3. [completeAuth] validates and consumes `state`, exchanges `code` at
///      `POST <haUrl>/auth/token` for a short-lived `access_token`, then opens a
///      brief WebSocket to `<haUrl>/api/websocket` and invokes
///      `auth/long_lived_access_token` (10-year lifespan).
///   4. Caller saves `haUrl` and the minted LLAT into `HubConfig`.
class HaOAuthService {
  static const Duration _pendingTtl = Duration(minutes: 10);
  static const int _maxPending = 32;
  static const int _llatLifespanDays = 3650; // 10 years
  static const Duration _ioTimeout = Duration(seconds: 15);
  static const Duration _defaultDiscoveryDuration =
      Duration(milliseconds: 2500);

  final Dio _dio;
  final WebSocketChannel Function(Uri uri) _wsConnect;
  final DateTime Function() _now;
  final Future<List<DiscoveredHaInstance>> Function(Duration timeout)?
      _discoverOverride;

  final Map<String, _PendingHaAuth> _pending = {};

  HaOAuthService({
    Dio? dio,
    WebSocketChannel Function(Uri uri)? wsConnect,
    DateTime Function()? now,
    Future<List<DiscoveredHaInstance>> Function(Duration timeout)?
        discoverOverride,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: _ioTimeout,
              receiveTimeout: _ioTimeout,
              sendTimeout: _ioTimeout,
            )),
        _wsConnect = wsConnect ?? WebSocketChannel.connect,
        _now = now ?? DateTime.now,
        _discoverOverride = discoverOverride;

  /// Normalizes and validates a Home Assistant base URL.
  ///
  /// Accepts `http://` or `https://` URLs (prepending `http://` when no scheme
  /// is supplied), strips trailing slashes, and rejects non-HTTP schemes.
  static String normalizeHaUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw const HaOAuthException('Enter a Home Assistant URL first.');
    }
    final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const HaOAuthException(
        'Enter a valid http:// or https:// Home Assistant URL.',
      );
    }
    // Strip trailing slashes and any query/fragment so path joins are clean.
    final cleanPath = uri.path.replaceAll(RegExp(r'/+$'), '');
    final normalized = Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo.isNotEmpty ? uri.userInfo : null,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: cleanPath,
    );
    return normalized.toString();
  }

  /// Normalizes the YAHK web portal origin used as OAuth `client_id` /
  /// `redirect_uri` base (e.g. `http://10.0.1.3:8090`).
  static String normalizeOrigin(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const HaOAuthException('Invalid kiosk portal origin.');
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    ).toString();
  }

  /// Checks that [haUrl] is reachable from the kiosk and responds as a Home
  /// Assistant server (`GET <haUrl>/auth/providers`) before redirecting the
  /// user's browser off the portal. Throws [HaOAuthException] with a clear
  /// message if unreachable.
  Future<void> verifyReachable(String rawHaUrl) async {
    final haUrl = normalizeHaUrl(rawHaUrl);
    try {
      final resp = await _dio.get<dynamic>(
        '$haUrl/auth/providers',
        options: Options(
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
          validateStatus: (_) => true,
        ),
      );
      final code = resp.statusCode ?? 0;
      if (code < 200 || code >= 300) {
        throw HaOAuthException(
          'Home Assistant at $haUrl returned HTTP $code — check the URL.',
        );
      }
    } on HaOAuthException {
      rethrow;
    } on DioException catch (e) {
      Log.w('HA-OAuth', 'Reachability check failed for $haUrl: ${e.message}');
      throw HaOAuthException(
        'YAHK could not reach Home Assistant at $haUrl — check the URL and network.',
      );
    } catch (e) {
      Log.w('HA-OAuth', 'Reachability check error for $haUrl: $e');
      throw HaOAuthException(
        'YAHK could not reach Home Assistant at $haUrl.',
      );
    }
  }

  /// Begins an OAuth2 flow and returns the Home Assistant authorize URL.
  HaAuthStartResult startAuth({
    required String rawHaUrl,
    required String clientOrigin,
  }) {
    final haUrl = normalizeHaUrl(rawHaUrl);
    final origin = normalizeOrigin(clientOrigin);
    final clientId = '$origin/';
    final redirectUri = '$origin/auth/ha/callback';

    _pruneExpired();
    if (_pending.length >= _maxPending) {
      _pending.remove(_pending.keys.first);
    }

    final state = _generateState();
    _pending[state] = _PendingHaAuth(
      haUrl: haUrl,
      clientId: clientId,
      redirectUri: redirectUri,
      createdAt: _now(),
    );

    final authorizeUri = Uri.parse('$haUrl/auth/authorize').replace(
      queryParameters: {
        'client_id': clientId,
        'redirect_uri': redirectUri,
        'state': state,
      },
    );

    return HaAuthStartResult(
      authorizeUrl: authorizeUri.toString(),
      state: state,
      haUrl: haUrl,
    );
  }

  /// Completes an OAuth2 callback: validates `state`, exchanges `code` for an
  /// access token, and mints a Long-Lived Access Token over the HA WebSocket.
  Future<HaAuthCompleteResult> completeAuth({
    required String code,
    required String state,
    String clientName = 'YAHK',
  }) async {
    _pruneExpired();
    final pending = _pending.remove(state);
    if (pending == null) {
      throw const HaOAuthException(
        'Sign-in session expired or is invalid. Please try again.',
      );
    }
    if (code.trim().isEmpty) {
      throw const HaOAuthException(
        'Home Assistant did not return an authorization code.',
      );
    }

    final accessToken = await _exchangeCode(
      haUrl: pending.haUrl,
      code: code.trim(),
      clientId: pending.clientId,
    );

    final llat = await _mintLongLivedToken(
      haUrl: pending.haUrl,
      accessToken: accessToken,
      clientName: clientName.trim().isEmpty ? 'YAHK' : clientName.trim(),
    );

    return HaAuthCompleteResult(
      haUrl: pending.haUrl,
      longLivedToken: llat,
    );
  }

  /// Discovers Home Assistant instances on the local network via mDNS
  /// (`_home-assistant._tcp`). Returns an empty list if discovery is
  /// unavailable or finds nothing within [timeout].
  Future<List<DiscoveredHaInstance>> discoverInstances({
    Duration timeout = _defaultDiscoveryDuration,
  }) async {
    if (_discoverOverride != null) {
      return _discoverOverride(timeout);
    }
    final found = <String, DiscoveredHaInstance>{};
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? sub;
    try {
      discovery = BonsoirDiscovery(type: '_home-assistant._tcp');
      await discovery.initialize();
      sub = discovery.eventStream?.listen((event) {
        if (event is BonsoirDiscoveryServiceFoundEvent) {
          event.service.resolve(discovery!.serviceResolver);
        } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
          final instance = _instanceFromService(event.service);
          if (instance != null) {
            found[instance.url] = instance;
          }
        }
      });
      await discovery.start();
      await Future<void>.delayed(timeout);
    } catch (e) {
      Log.w('HA-OAuth', 'mDNS discovery unavailable: $e');
    } finally {
      await sub?.cancel();
      try {
        await discovery?.stop();
      } catch (_) {}
    }
    final list = found.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  static DiscoveredHaInstance? _instanceFromService(BonsoirService service) {
    final attrs = service.attributes;
    final rawUrl = attrs['internal_url'] ?? attrs['base_url'] ?? '';
    String? url;
    if (rawUrl.isNotEmpty) {
      try {
        url = normalizeHaUrl(rawUrl);
      } catch (_) {}
    }
    if (url == null) {
      final host = service.hostAddress;
      if (host == null || host.isEmpty) return null;
      final cleanHost = host.endsWith('.')
          ? host.substring(0, host.length - 1)
          : host;
      final port = service.port > 0 ? service.port : 8123;
      url = 'http://$cleanHost:$port';
    }
    final name = (attrs['location_name'] ?? '').trim().isNotEmpty
        ? attrs['location_name']!.trim()
        : (service.name.trim().isNotEmpty ? service.name.trim() : 'Home Assistant');
    final version = (attrs['version'] ?? '').trim();
    return DiscoveredHaInstance(name: name, url: url, version: version);
  }

  Future<String> _exchangeCode({
    required String haUrl,
    required String code,
    required String clientId,
  }) async {
    try {
      final resp = await _dio.post<dynamic>(
        '$haUrl/auth/token',
        data: {
          'grant_type': 'authorization_code',
          'code': code,
          'client_id': clientId,
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.json,
        ),
      );
      final data = resp.data is Map
          ? Map<String, dynamic>.from(resp.data as Map)
          : (resp.data is String
              ? jsonDecode(resp.data as String) as Map<String, dynamic>
              : const <String, dynamic>{});
      final token = data['access_token'] as String?;
      if (token == null || token.isEmpty) {
        throw const HaOAuthException(
          'Home Assistant token exchange returned no access token.',
        );
      }
      return token;
    } on HaOAuthException {
      rethrow;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      Log.w('HA-OAuth', 'Token exchange failed (HTTP $status): ${e.message}');
      throw HaOAuthException(
        status != null
            ? 'Home Assistant rejected the sign-in (HTTP $status).'
            : 'Could not reach Home Assistant to complete sign-in.',
      );
    } catch (e) {
      Log.w('HA-OAuth', 'Token exchange error: $e');
      throw const HaOAuthException(
        'Unexpected error exchanging Home Assistant authorization code.',
      );
    }
  }

  Future<String> _mintLongLivedToken({
    required String haUrl,
    required String accessToken,
    required String clientName,
  }) async {
    final base = Uri.parse(haUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = base.replace(
      scheme: wsScheme,
      path: '${base.path}/api/websocket',
    );

    final channel = _wsConnect(wsUri);
    try {
      await channel.ready.timeout(_ioTimeout);
      final it = StreamIterator<dynamic>(channel.stream);
      try {
        Future<Map<String, dynamic>> nextMsg() async {
          final hasNext = await it.moveNext().timeout(_ioTimeout);
          if (!hasNext) {
            throw const HaOAuthException(
              'Home Assistant closed the connection before issuing a token.',
            );
          }
          final raw = it.current;
          final decoded = raw is String ? jsonDecode(raw) : raw;
          if (decoded is! Map) {
            throw const HaOAuthException(
              'Unexpected response from Home Assistant WebSocket.',
            );
          }
          return Map<String, dynamic>.from(decoded);
        }

        // 1. Expect auth_required
        final hello = await nextMsg();
        if (hello['type'] != 'auth_required') {
          throw const HaOAuthException(
            'Unexpected handshake from Home Assistant.',
          );
        }

        // 2. Authenticate with short-lived access_token
        channel.sink.add(jsonEncode({
          'type': 'auth',
          'access_token': accessToken,
        }));

        final authResp = await nextMsg();
        if (authResp['type'] != 'auth_ok') {
          throw const HaOAuthException(
            'Home Assistant rejected the temporary access token.',
          );
        }

        // 3. Request Long-Lived Access Token (retry once with unique suffix if
        //    a token with this client_name already exists in HA).
        Future<Map<String, dynamic>> requestLlat(int id, String name) async {
          channel.sink.add(jsonEncode({
            'id': id,
            'type': 'auth/long_lived_access_token',
            'client_name': name,
            'lifespan': _llatLifespanDays,
          }));
          while (true) {
            final msg = await nextMsg();
            if (msg['type'] == 'result' && msg['id'] == id) {
              return msg;
            }
          }
        }

        var result = await requestLlat(1, clientName);
        if (result['success'] != true) {
          final errMap = result['error'];
          final errMsg = errMap is Map
              ? (errMap['message']?.toString() ?? '')
              : '';
          if (errMsg.toLowerCase().contains('already exists')) {
            final suffix = _shortTag();
            result = await requestLlat(2, '$clientName ($suffix)');
          }
        }

        if (result['success'] != true) {
          final errMap = result['error'];
          final errMsg = errMap is Map
              ? (errMap['message']?.toString() ?? 'Unknown error')
              : 'Unknown error';
          throw HaOAuthException(
            'Home Assistant could not create a long-lived token: $errMsg',
          );
        }

        final llat = result['result'] as String?;
        if (llat == null || llat.isEmpty) {
          throw const HaOAuthException(
            'Home Assistant returned an empty long-lived token.',
          );
        }
        return llat;
      } finally {
        await it.cancel();
      }
    } on HaOAuthException {
      rethrow;
    } on TimeoutException {
      throw const HaOAuthException(
        'Timed out waiting for Home Assistant to issue a long-lived token.',
      );
    } catch (e) {
      Log.w('HA-OAuth', 'WebSocket LLAT mint error: $e');
      throw const HaOAuthException(
        'Could not create a long-lived token from Home Assistant.',
      );
    } finally {
      try {
        await channel.sink.close();
      } catch (_) {}
    }
  }

  void _pruneExpired() {
    final cutoff = _now().subtract(_pendingTtl);
    _pending.removeWhere((_, v) => v.createdAt.isBefore(cutoff));
  }

  static String _generateState() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return List.generate(32, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static String _shortTag() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(4, (_) => chars[rng.nextInt(chars.length)]).join();
  }
}

final haOAuthServiceProvider = Provider<HaOAuthService>((ref) {
  return HaOAuthService();
});
