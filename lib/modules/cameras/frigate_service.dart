import 'dart:async';
import 'dart:io' show Socket;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../utils/logger.dart';
import '../../models/frigate_event.dart';
import '../../config/hub_config.dart';
import '../../services/home_assistant_service.dart';

/// Provides Frigate NVR camera feeds and detection events.
///
/// Camera discovery and event history come from Frigate's REST API.
/// Real-time events (doorbell press, person detected) arrive via HA
/// WebSocket — Frigate's HA integration creates binary_sensor entities
/// that flip on/off when detections occur. This avoids needing a direct
/// MQTT connection to Frigate.
class FrigateService {
  final Dio _dio;
  final String _baseUrl;
  final String _username;
  final String _password;
  final HomeAssistantService _ha;
  final _eventController = StreamController<FrigateEvent>.broadcast();
  final List<FrigateCamera> _cameras = [];
  final _camerasChanged = ValueNotifier<int>(0);
  bool _loading = false;
  bool _disposed = false;
  StreamSubscription? _entitySub;
  String? _jwtToken;
  DateTime? _tokenExpiry;

  FrigateService({
    required String baseUrl,
    required HomeAssistantService ha,
    String username = '',
    String password = '',
  })  : _baseUrl = baseUrl,
        _ha = ha,
        _username = username,
        _password = password,
        _dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 30),
        ));

  bool get _hasCredentials => _username.isNotEmpty && _password.isNotEmpty;

  /// Authenticates with Frigate via POST /api/login.
  ///
  /// Frigate returns a JWT token either as `access_token` in the JSON body
  /// or as a `frigate_token` cookie in Set-Cookie headers. Both are checked.
  /// Tokens are cached for 12 hours before refresh.
  Future<bool> _authenticate() async {
    if (!_hasCredentials) return false;
    try {
      final response = await _dio.post('/api/login', data: {
        'user': _username,
        'password': _password,
      });
      if (response.statusCode == 200) {
        // Check JSON body for access_token
        final data = response.data;
        if (data is Map<String, dynamic> && data.containsKey('access_token')) {
          _jwtToken = data['access_token'] as String?;
        }
        // Fallback: check Set-Cookie header for frigate_token
        if (_jwtToken == null) {
          final cookies = response.headers.map['set-cookie'];
          if (cookies != null) {
            for (final cookie in cookies) {
              final match = RegExp(r'frigate_token=([^;]+)').firstMatch(cookie);
              if (match != null) {
                _jwtToken = match.group(1);
                break;
              }
            }
          }
        }
        if (_jwtToken != null) {
          _tokenExpiry = DateTime.now().add(const Duration(hours: 12));
          _dio.options.headers['Authorization'] = 'Bearer $_jwtToken';
          _dio.options.headers['Cookie'] = 'frigate_token=$_jwtToken';
          Log.d('Frigate', 'Authenticated successfully');
          return true;
        }
      }
    } catch (e) {
      Log.e('Frigate', 'Authentication failed: $e');
    }
    return false;
  }

  /// Refreshes the JWT token if it is close to expiry (within 30 minutes).
  Future<void> _refreshTokenIfNeeded() async {
    if (!_hasCredentials) return;
    if (_jwtToken == null || _tokenExpiry == null) {
      await _authenticate();
      return;
    }
    if (DateTime.now().isAfter(_tokenExpiry!.subtract(const Duration(minutes: 30)))) {
      await _authenticate();
    }
  }

  Stream<FrigateEvent> get eventStream => _eventController.stream;
  List<FrigateCamera> get cameras => List.unmodifiable(_cameras);
  ValueListenable<int> get camerasListenable => _camerasChanged;
  bool get isLoading => _loading;

  void _notifyCameras() {
    if (!_disposed) _camerasChanged.value++;
  }

  /// Auth headers for image/video requests against Frigate (Bearer + cookie
  /// so both Frigate's API and nginx `auth_request` accept them).
  Map<String, String> get authHeaders => _jwtToken == null
      ? const {}
      : {
          'Authorization': 'Bearer $_jwtToken',
          'Cookie': 'frigate_token=$_jwtToken',
        };

  bool? _rtspReachable;

  /// Probes TCP port 8554 once in the background so we know whether go2rtc's
  /// direct RTSP port is reachable before the user taps a camera.
  Future<void> _probeRtsp() async {
    if (_rtspReachable != null) return;
    final host = Uri.tryParse(_baseUrl)?.host ?? '';
    if (host.isEmpty) {
      _rtspReachable = false;
      return;
    }
    try {
      final sock = await Socket.connect(
        host,
        8554,
        timeout: const Duration(milliseconds: 800),
      );
      sock.destroy();
      _rtspReachable = true;
    } catch (_) {
      _rtspReachable = false;
    }
    Log.d('Frigate',
        'RTSP port 8554 on $host: ${_rtspReachable! ? "reachable" : "unreachable (using HTTP MJPEG)"}');
  }

  /// Resolves the best live stream URL for [camera] synchronously:
  /// - Uses direct go2rtc RTSP (`rtsp://<host>:8554/<name>`) when port 8554
  ///   was probed reachable (non-HTTPS LAN and direct-LAN HTTPS installs).
  /// - Uses Frigate's authenticated HTTP(S) MJPEG feed
  ///   (`<baseUrl>/api/<name>?fps=10&height=720`) when port 8554 is unreachable
  ///   (e.g. behind Nginx Proxy Manager).
  String streamUrlFor(FrigateCamera camera) {
    if (_rtspReachable == true) return camera.rtspUrl;
    if (_rtspReachable == false) return camera.mjpegStreamUrl;
    // Probe still in flight (or unit test): default to MJPEG for HTTPS/auth,
    // RTSP for plain LAN HTTP.
    return (_baseUrl.startsWith('https://') || _hasCredentials)
        ? camera.mjpegStreamUrl
        : camera.rtspUrl;
  }

  /// Parses camera names from Frigate's /api/config response.
  /// Cameras are sorted alphabetically for consistent grid ordering.
  static List<FrigateCamera> parseCameras({
    required Map<String, dynamic> configJson,
    required String baseUrl,
  }) {
    final camerasMap = configJson['cameras'] as Map<String, dynamic>? ?? {};
    final names = camerasMap.keys.toList()..sort();
    return names.map((name) => FrigateCamera.fromEntry(name, baseUrl)).toList();
  }

  static List<FrigateEvent> parseEvents({
    required List<dynamic> eventsJson,
    required String baseUrl,
  }) {
    return eventsJson
        .map((e) =>
            FrigateEvent.fromJson(e as Map<String, dynamic>, baseUrl))
        .toList();
  }

  /// Fetches the camera list from Frigate's configuration endpoint.
  Future<void> loadCameras() async {
    await _refreshTokenIfNeeded();
    final response = await _dio.get('/api/config');
    _cameras.clear();
    _cameras.addAll(parseCameras(
      configJson: response.data as Map<String, dynamic>,
      baseUrl: _baseUrl,
    ));
    _notifyCameras();
    unawaited(_probeRtsp());
  }

  Future<List<FrigateEvent>> getRecentEvents({int limit = 20}) async {
    await _refreshTokenIfNeeded();
    final response =
        await _dio.get('/api/events', queryParameters: {'limit': limit});
    return parseEvents(
      eventsJson: response.data as List<dynamic>,
      baseUrl: _baseUrl,
    );
  }

  /// Listens for Frigate detection events via HA binary_sensor entities.
  /// Frigate's HA integration creates entities like:
  ///   binary_sensor.front_door_person — flips to "on" when a person is detected
  void listenForHaEvents() {
    _entitySub = _ha.entityStream.listen((entity) {
      if (entity.domain == 'binary_sensor' &&
          entity.entityId.contains('frigate') &&
          entity.isOn) {
        var suffix = entity.entityId.split('.').last;
        // Strip common Frigate entity prefixes (e.g. "frigate_front_yard_person")
        if (suffix.startsWith('frigate_')) {
          suffix = suffix.substring('frigate_'.length);
        }
        final parts = suffix.split('_');
        if (parts.length >= 2) {
          final label = parts.last;
          final camera = parts.sublist(0, parts.length - 1).join('_');
          _eventController.add(FrigateEvent(
            id: 'ha-${DateTime.now().millisecondsSinceEpoch}',
            camera: camera,
            label: label,
            score: 1.0,
            startTime: DateTime.now(),
          ));
        }
      }
    });
  }

  String snapshotUrl(String cameraName) =>
      '$_baseUrl/api/$cameraName/latest.jpg';

  /// Opens Frigate's authenticated MJPEG live stream (`/api/<camera>?fps=10&height=720`)
  /// as a byte stream. Used when raw RTSP port 8554 is unreachable behind a proxy.
  Future<Stream<List<int>>> openMjpegStream(
    FrigateCamera camera, {
    CancelToken? cancelToken,
  }) async {
    await _refreshTokenIfNeeded();
    final response = await _dio.get<ResponseBody>(
      camera.mjpegStreamUrl,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: Duration.zero,
      ),
    );
    return response.data!.stream;
  }

  /// Queries Frigate's /api/stats and returns the current camera_fps for the
  /// named camera, or null if unavailable. A value at or near 0 means
  /// Frigate's ffmpeg is no longer receiving frames from the camera — the
  /// definitive source-side health signal for stream stall detection.
  Future<double?> getCameraFps(String cameraName) async {
    try {
      await _refreshTokenIfNeeded();
      final response = await _dio.get('/api/stats');
      final data = response.data;
      if (data is! Map<String, dynamic>) return null;
      final cameras = data['cameras'] as Map<String, dynamic>?;
      final cam = cameras?[cameraName] as Map<String, dynamic>?;
      final fps = cam?['camera_fps'];
      if (fps is num) return fps.toDouble();
    } catch (e) {
      Log.w('Frigate', 'getCameraFps($cameraName) failed: $e');
    }
    return null;
  }

  void dispose() {
    _disposed = true;
    _entitySub?.cancel();
    _eventController.close();
    _camerasChanged.dispose();
    _dio.close();
  }
}

final frigateServiceProvider = Provider<FrigateService>((ref) {
  final creds = ref.watch(hubConfigProvider.select(
    (c) => (c.frigateUrl, c.frigateUsername, c.frigatePassword),
  ));
  final (frigateUrl, frigateUsername, frigatePassword) = creds;
  final ha = ref.watch(homeAssistantServiceProvider);
  final service = FrigateService(
    baseUrl: frigateUrl,
    ha: ha,
    username: frigateUsername,
    password: frigatePassword,
  );
  ref.onDispose(() => service.dispose());
  if (frigateUrl.isNotEmpty) {
    service._loading = true;
    // Authenticate first if credentials are configured, then load cameras.
    Future<void> init() async {
      try {
        if (service._hasCredentials) {
          await service._authenticate();
        }
        await service.loadCameras();
      } catch (e) {
        Log.e('Frigate', 'Initialization failed: $e');
      } finally {
        service._loading = false;
        service._notifyCameras();
      }
    }
    unawaited(init());
    service.listenForHaEvents();
  }
  return service;
});
