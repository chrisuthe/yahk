import 'dart:async';
import 'dart:convert';

import 'package:bonsoir/bonsoir.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/logger.dart';
import 'ha_oauth_service.dart';

/// A LAN server discovered via mDNS (e.g. Music Assistant `_mass._tcp`).
class DiscoveredServiceInstance {
  final String name;
  final String url;
  final String version;

  const DiscoveredServiceInstance({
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

/// Result of signing in and minting a long-lived API key / token.
class ServiceLinkResult {
  final String url;
  final String token;

  const ServiceLinkResult({
    required this.url,
    required this.token,
  });
}

/// User-facing error thrown when linking Immich, Mealie, or Music Assistant.
class ServiceLinkException implements Exception {
  final String message;
  const ServiceLinkException(this.message);

  @override
  String toString() => message;
}

/// Signs in to self-hosted services (Immich, Mealie, Music Assistant) using
/// one-time user credentials, immediately mints a dedicated long-lived API
/// key/token named for this YAHK kiosk, and discards the password.
///
/// Also provides mDNS discovery for Music Assistant (`_mass._tcp`).
class ServiceAuthLinker {
  static const Duration _ioTimeout = Duration(seconds: 12);
  static const Duration _defaultDiscoveryDuration =
      Duration(milliseconds: 2500);

  /// Read-only scopes for Immich API keys (least privilege). If an Immich
  /// version rejects any scope name with 400, [linkImmich] falls back to
  /// `["all"]`.
  static const List<String> _immichReadPermissions = [
    'album.read',
    'asset.read',
    'asset.view',
    'asset.download',
    'face.read',
    'memory.read',
    'person.read',
    'person.statistics',
    'server.about',
  ];

  final Dio _dio;
  final Future<List<DiscoveredServiceInstance>> Function(Duration timeout)?
      _discoverMaOverride;

  ServiceAuthLinker({
    Dio? dio,
    Future<List<DiscoveredServiceInstance>> Function(Duration timeout)?
        discoverMaOverride,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: _ioTimeout,
              receiveTimeout: _ioTimeout,
              sendTimeout: _ioTimeout,
            )),
        _discoverMaOverride = discoverMaOverride;

  /// Normalizes an `http://` or `https://` service URL (prepending `http://`
  /// when no scheme is supplied). Throws [ServiceLinkException] if invalid.
  static String normalizeUrl(String raw, {required String serviceName}) {
    try {
      return HaOAuthService.normalizeHaUrl(raw);
    } on HaOAuthException {
      throw ServiceLinkException(
        'Enter a valid http:// or https:// $serviceName URL.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Immich
  // ---------------------------------------------------------------------------

  /// Logs in to Immich (`POST /api/auth/login`), mints a dedicated API key via
  /// `POST /api/api-keys`, and logs out the temporary session. Never stores or
  /// logs the user's password.
  Future<ServiceLinkResult> linkImmich({
    required String rawUrl,
    required String email,
    required String password,
    String keyName = 'YAHK',
  }) async {
    final baseUrl = normalizeUrl(rawUrl, serviceName: 'Immich');
    final trimmedEmail = email.trim();
    if (trimmedEmail.isEmpty || password.isEmpty) {
      throw const ServiceLinkException('Enter your Immich email and password.');
    }

    // 1. Exchange email + password for a short-lived accessToken.
    String accessToken;
    try {
      final loginResp = await _dio.post<dynamic>(
        '$baseUrl/api/auth/login',
        data: {
          'email': trimmedEmail,
          'password': password,
        },
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
        ),
      );
      final data = _asMap(loginResp.data);
      final tok = data['accessToken'] as String?;
      if (tok == null || tok.isEmpty) {
        throw const ServiceLinkException(
          'Immich login succeeded but returned no access token.',
        );
      }
      accessToken = tok;
    } on ServiceLinkException {
      rethrow;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const ServiceLinkException('Invalid Immich email or password.');
      }
      Log.w('Link-Immich', 'Login failed (HTTP $code): ${e.message}');
      throw ServiceLinkException(
        code != null
            ? 'Immich returned HTTP $code during sign-in.'
            : 'Could not reach Immich at $baseUrl.',
      );
    }

    // 2. Mint a dedicated API key (try least-privilege read scopes first, fall
    //    back to ["all"] if the server version doesn't recognize a scope name).
    final cleanName = keyName.trim().isEmpty ? 'YAHK' : keyName.trim();
    try {
      final secret = await _createImmichApiKey(
        baseUrl: baseUrl,
        accessToken: accessToken,
        name: cleanName,
      );
      return ServiceLinkResult(url: baseUrl, token: secret);
    } finally {
      // Best-effort cleanup of the temporary login session.
      try {
        await _dio.post<dynamic>(
          '$baseUrl/api/auth/logout',
          options: Options(
            headers: {'Authorization': 'Bearer $accessToken'},
            validateStatus: (_) => true,
          ),
        );
      } catch (_) {}
    }
  }

  Future<String> _createImmichApiKey({
    required String baseUrl,
    required String accessToken,
    required String name,
  }) async {
    Future<Response<dynamic>> attempt(List<String> permissions) {
      return _dio.post<dynamic>(
        '$baseUrl/api/api-keys',
        data: {
          'name': name,
          'permissions': permissions,
        },
        options: Options(
          headers: {'Authorization': 'Bearer $accessToken'},
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );
    }

    try {
      var resp = await attempt(_immichReadPermissions);
      if (resp.statusCode == 400) {
        resp = await attempt(const ['all']);
      }
      final code = resp.statusCode ?? 0;
      if (code < 200 || code >= 300) {
        throw ServiceLinkException(
          'Immich could not create an API key (HTTP $code).',
        );
      }
      final data = _asMap(resp.data);
      final secret = data['secret'] as String?;
      if (secret == null || secret.isEmpty) {
        throw const ServiceLinkException(
          'Immich created an API key but returned no secret.',
        );
      }
      return secret;
    } on ServiceLinkException {
      rethrow;
    } on DioException catch (e) {
      Log.w('Link-Immich', 'API key creation failed: ${e.message}');
      throw const ServiceLinkException(
        'Could not create an Immich API key.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Mealie
  // ---------------------------------------------------------------------------

  /// Logs in to Mealie (`POST /api/auth/token`) and mints a long-lived API
  /// token (`POST /api/users/api-tokens`). Never stores or logs the password.
  Future<ServiceLinkResult> linkMealie({
    required String rawUrl,
    required String username,
    required String password,
    String tokenName = 'YAHK',
  }) async {
    final baseUrl = normalizeUrl(rawUrl, serviceName: 'Mealie');
    final trimmedUser = username.trim();
    if (trimmedUser.isEmpty || password.isEmpty) {
      throw const ServiceLinkException(
        'Enter your Mealie username/email and password.',
      );
    }

    // 1. OAuth2 password-bearer login for a temporary JWT.
    String accessToken;
    try {
      final loginResp = await _dio.post<dynamic>(
        '$baseUrl/api/auth/token',
        data: {
          'username': trimmedUser,
          'password': password,
          'grant_type': 'password',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.json,
        ),
      );
      final data = _asMap(loginResp.data);
      final tok = data['access_token'] as String?;
      if (tok == null || tok.isEmpty) {
        throw const ServiceLinkException(
          'Mealie login succeeded but returned no access token.',
        );
      }
      accessToken = tok;
    } on ServiceLinkException {
      rethrow;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 401 || code == 403) {
        throw const ServiceLinkException(
          'Invalid Mealie username or password.',
        );
      }
      Log.w('Link-Mealie', 'Login failed (HTTP $code): ${e.message}');
      throw ServiceLinkException(
        code != null
            ? 'Mealie returned HTTP $code during sign-in.'
            : 'Could not reach Mealie at $baseUrl.',
      );
    }

    // 2. Mint a long-lived API token.
    final cleanName = tokenName.trim().isEmpty ? 'YAHK' : tokenName.trim();
    try {
      final tokenResp = await _dio.post<dynamic>(
        '$baseUrl/api/users/api-tokens',
        data: {'name': cleanName},
        options: Options(
          headers: {'Authorization': 'Bearer $accessToken'},
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
        ),
      );
      final data = _asMap(tokenResp.data);
      final apiToken = data['token'] as String?;
      if (apiToken == null || apiToken.isEmpty) {
        throw const ServiceLinkException(
          'Mealie did not return a long-lived API token.',
        );
      }
      return ServiceLinkResult(url: baseUrl, token: apiToken);
    } on ServiceLinkException {
      rethrow;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      Log.w('Link-Mealie', 'API token creation failed (HTTP $code): ${e.message}');
      throw ServiceLinkException(
        code != null
            ? 'Mealie could not create an API token (HTTP $code).'
            : 'Could not reach Mealie to create an API token.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Music Assistant
  // ---------------------------------------------------------------------------

  /// Discovers Music Assistant servers on the LAN via mDNS (`_mass._tcp`).
  Future<List<DiscoveredServiceInstance>> discoverMusicAssistant({
    Duration timeout = _defaultDiscoveryDuration,
  }) async {
    if (_discoverMaOverride != null) {
      return _discoverMaOverride(timeout);
    }
    final found = <String, DiscoveredServiceInstance>{};
    BonsoirDiscovery? discovery;
    StreamSubscription<BonsoirDiscoveryEvent>? sub;
    try {
      discovery = BonsoirDiscovery(type: '_mass._tcp');
      await discovery.initialize();
      sub = discovery.eventStream?.listen((event) {
        if (event is BonsoirDiscoveryServiceFoundEvent) {
          event.service.resolve(discovery!.serviceResolver);
        } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
          final inst = _maInstanceFromService(event.service);
          if (inst != null) {
            found[inst.url] = inst;
          }
        }
      });
      await discovery.start();
      await Future<void>.delayed(timeout);
    } catch (e) {
      Log.w('Link-MA', 'mDNS discovery unavailable: $e');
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

  static DiscoveredServiceInstance? _maInstanceFromService(
    BonsoirService service,
  ) {
    final attrs = service.attributes;
    final rawUrl = attrs['base_url'] ?? '';
    String? url;
    if (rawUrl.isNotEmpty) {
      try {
        url = HaOAuthService.normalizeHaUrl(rawUrl);
      } catch (_) {}
    }
    if (url == null) {
      final host = service.hostAddress;
      if (host == null || host.isEmpty) return null;
      final cleanHost = host.endsWith('.')
          ? host.substring(0, host.length - 1)
          : host;
      final port = service.port > 0 ? service.port : 8095;
      url = 'http://$cleanHost:$port';
    }
    final name = service.name.trim().isNotEmpty
        ? service.name.trim()
        : 'Music Assistant';
    final version = (attrs['server_version'] ?? attrs['version'] ?? '').trim();
    return DiscoveredServiceInstance(name: name, url: url, version: version);
  }

  /// Signs in to Music Assistant 2.7+ (`POST /auth/login`) and upgrades the
  /// session into a long-lived token (`POST /api` `auth/token/create`).
  ///
  /// Tries `provider_id: "builtin"` first, falling back to `"homeassistant"` if
  /// the server rejects the builtin provider. Never stores or logs the password.
  Future<ServiceLinkResult> linkMusicAssistant({
    required String rawUrl,
    required String username,
    required String password,
    String tokenName = 'YAHK',
  }) async {
    final baseUrl = normalizeUrl(rawUrl, serviceName: 'Music Assistant');
    final trimmedUser = username.trim();
    if (trimmedUser.isEmpty || password.isEmpty) {
      throw const ServiceLinkException(
        'Enter your Music Assistant username and password.',
      );
    }

    final cleanName = tokenName.trim().isEmpty ? 'YAHK' : tokenName.trim();

    Future<Response<dynamic>> tryLogin(String providerId) {
      return _dio.post<dynamic>(
        '$baseUrl/auth/login',
        data: {
          'provider_id': providerId,
          'credentials': {
            'username': trimmedUser,
            'password': password,
          },
          'device_name': cleanName,
        },
        options: Options(
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );
    }

    String sessionToken;
    try {
      var resp = await tryLogin('builtin');
      var code = resp.statusCode ?? 0;
      var data = _asMap(resp.data);
      if (code < 200 || code >= 300 || data['success'] == false) {
        // Some installations authenticate users via Home Assistant provider.
        final haResp = await tryLogin('homeassistant');
        final haCode = haResp.statusCode ?? 0;
        final haData = _asMap(haResp.data);
        if (haCode >= 200 && haCode < 300 && haData['success'] != false) {
          resp = haResp;
          code = haCode;
          data = haData;
        }
      }

      if (code == 401 || code == 403 || data['success'] == false) {
        final err = (data['error'] as String?)?.trim();
        throw ServiceLinkException(
          (err != null && err.isNotEmpty)
              ? err
              : 'Invalid Music Assistant username or password.',
        );
      }
      if (code < 200 || code >= 300) {
        throw ServiceLinkException(
          'Music Assistant returned HTTP $code during sign-in.',
        );
      }

      final tok = (data['access_token'] ?? data['token']) as String?;
      if (tok == null || tok.isEmpty) {
        throw const ServiceLinkException(
          'Music Assistant login succeeded but returned no access token.',
        );
      }
      sessionToken = tok;
    } on ServiceLinkException {
      rethrow;
    } on DioException catch (e) {
      Log.w('Link-MA', 'Login failed: ${e.message}');
      throw ServiceLinkException(
        'Could not reach Music Assistant at $baseUrl.',
      );
    }

    // Upgrade to a dedicated long-lived token via POST /api (best-effort: if
    // the server doesn't expose auth/token/create over HTTP, keep sessionToken).
    try {
      final tokenResp = await _dio.post<dynamic>(
        '$baseUrl/api',
        data: {
          'message_id': '1',
          'command': 'auth/token/create',
          'args': {'name': cleanName},
        },
        options: Options(
          headers: {'Authorization': 'Bearer $sessionToken'},
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
          validateStatus: (_) => true,
        ),
      );
      final status = tokenResp.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        final raw = tokenResp.data;
        if (raw is String && raw.isNotEmpty) {
          return ServiceLinkResult(url: baseUrl, token: raw);
        }
        final map = _asMap(raw);
        final minted = (map['result'] ?? map['token']) as String?;
        if (minted != null && minted.isNotEmpty) {
          return ServiceLinkResult(url: baseUrl, token: minted);
        }
        Log.w('Link-MA',
            'Long-lived token upgrade returned HTTP $status with no token; storing the session token');
      } else {
        // The session token expires (30-day sliding window), so say so.
        Log.w('Link-MA',
            'Long-lived token upgrade failed (HTTP $status): ${_errorSummary(tokenResp.data)}; storing the session token');
      }
    } catch (e) {
      Log.w('Link-MA', 'Long-lived token upgrade fell back to login token: $e');
    }

    return ServiceLinkResult(url: baseUrl, token: sessionToken);
  }

  /// A short, token-free summary of an error response body for a log line.
  static String _errorSummary(dynamic raw) {
    final map = _asMap(raw);
    final err = map['error'] ?? map['details'] ?? map['error_code'];
    if (err != null) return '$err';
    return raw is String && raw.isNotEmpty ? '${raw.length}-char body' : 'empty body';
  }

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return const <String, dynamic>{};
  }
}

final serviceAuthLinkerProvider = Provider<ServiceAuthLinker>((ref) {
  return ServiceAuthLinker();
});
