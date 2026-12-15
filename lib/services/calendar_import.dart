import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/hub_config.dart';
import '../modules/calendar/calendar_actions.dart';
import '../modules/calendar/calendar_providers.dart';
import '../modules/calendar/models.dart';
import '../plugins/framework/plugin_router.dart';
import 'calendar_import_ai.dart';
import 'home_assistant_service.dart';

final calendarImportProvider = Provider((ref) => CalendarImport(ref.read));

const _api = '/api/calendar-import';
const _cookie = 'yahk_cal_import';
const _pairAgain = _Failure(
  401,
  'Scan the QR code on the kiosk Calendar screen.',
);
const _invalid = _Failure(
  400,
  'Check the title, dates and times of each event.',
);
const _large = _Failure(413, 'Too large. Try a screenshot of one page.');

class _Failure implements Exception {
  final int status;
  final String message;
  const _Failure(this.status, this.message);
}

/// The kiosk and HTTP server share this instance. Only the signing key
/// persists; a bookmark works across restarts, an unused pairing code does not.
class CalendarImport {
  CalendarImport(this._read, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final ProviderReader _read;
  final DateTime Function() _now;
  HubConfig get _config => _read(hubConfigProvider);
  HomeAssistantService get _ha => _read(homeAssistantServiceProvider);
  String get _key => _config.calendarImportGeneration;
  bool get _enabled => _config.calendarImportEnabled && _key.isNotEmpty;
  String? _code;
  late DateTime _expires;
  late String _generation;
  bool _extracting = false;
  bool _writing = false;
  final _created = <String>{};

  String issueCode() {
    _generation = _key;
    _expires = _now().add(const Duration(minutes: 5));
    return _code = HubConfig.generateApiKey();
  }

  String _sign(String payload) =>
      Hmac(sha256, utf8.encode(_key)).convert(utf8.encode(payload)).toString();

  void _pair(HttpResponse response, Map<String, dynamic> body) {
    if (_code == null ||
        _code != body['code'] ||
        _generation != _key ||
        !_now().isBefore(_expires)) {
      throw _pairAgain;
    }
    _code = null;
    const lifetime = Duration(days: 30);
    final expiry = _now().add(lifetime).millisecondsSinceEpoch;
    final payload = '$expiry.${HubConfig.generateApiKey()}';
    response.cookies.add(
      Cookie(_cookie, '$payload.${_sign(payload)}')
        ..path = _api
        ..httpOnly = true
        ..sameSite = SameSite.strict
        ..maxAge = lifetime.inSeconds,
    );
  }

  String _authorize(HttpRequest request) {
    final cookie = request.cookies.where((c) => c.name == _cookie).firstOrNull;
    final parts = cookie?.value.split('.');
    if (!_enabled ||
        parts == null ||
        parts.length != 3 ||
        (int.tryParse(parts.first) ?? 0) <= _now().millisecondsSinceEpoch ||
        _sign('${parts[0]}.${parts[1]}') != parts.last) {
      throw _pairAgain;
    }
    return parts[1];
  }

  List<CalendarSource> get _targets => _ha.isConnected
      ? writableCalendarSources(_config.calendarSources, _ha.entities)
      : const [];

  String get _unavailable => !_ha.isConnected
      ? 'Reconnect Home Assistant on the kiosk, then reload.'
      : 'Enable a writable Home Assistant calendar in Calendar settings, then reload.';

  Map<String, dynamic> _status() {
    final targets = _targets;
    return {
      'ready': targets.isNotEmpty,
      'message': targets.isEmpty ? _unavailable : '',
      'timezone': _config.timezone.isEmpty
          ? _now().timeZoneName
          : _config.timezone,
      'targets': [
        for (final s in targets)
          {'id': s.id, 'name': s.name.isEmpty ? s.id : s.name},
      ],
      'ai': _ha.isConnected && calendarAiAvailable(_ha),
      'disclosure':
          'Home Assistant AI Task may send this document to a cloud provider. '
          'Images are temporarily uploaded to Home Assistant. Provider retention may vary.',
    };
  }

  Future<void> handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(
        'Content-Security-Policy',
        "default-src 'self'; script-src 'self' 'unsafe-inline'; "
            "style-src 'unsafe-inline'; img-src 'self' data: blob:; worker-src 'self' blob:; "
            "object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      );
    response.headers.contentType = ContentType.json;
    try {
      final file = const {
        '/calendar/import': 'index.html',
        '/calendar/import/pdf.mjs': 'pdf.mjs',
        '/calendar/import/pdf.worker.mjs': 'pdf.worker.mjs',
      }[request.uri.path];
      if (file != null && request.method == 'GET') {
        final data = await rootBundle.load('assets/calendar_import/$file');
        response.headers.contentType = file.endsWith('.html')
            ? ContentType.html
            : ContentType('text', 'javascript', charset: 'utf-8');
        response.add(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } else {
        response.write(jsonEncode(await _dispatch(request)));
      }
    } on _Failure catch (e) {
      response.statusCode = e.status;
      response.write(jsonEncode({'error': e.message}));
    } catch (_) {
      // Neither malformed request fragments nor provider errors belong in logs.
      response.statusCode = 500;
      response.write(jsonEncode({'error': 'Import failed. Try manual entry.'}));
    } finally {
      await response.close();
    }
  }

  Future<Map<String, dynamic>> _dispatch(HttpRequest request) async {
    if (!_enabled) throw _pairAgain;
    final path = request.uri.path;
    if (path == '$_api/pair' && request.method == 'POST') {
      final body = await _body(request, 1024);
      if (!_enabled) throw _pairAgain;
      _pair(request.response, body);
      return {'ok': true};
    }
    _authorize(request);
    if (path == '$_api/status' && request.method == 'GET') return _status();
    if (request.method != 'POST') throw const _Failure(405, 'Use POST.');
    if (path == '$_api/extract') {
      if (_extracting) {
        throw const _Failure(
          409,
          'Another scan is running. Try again shortly.',
        );
      }
      _extracting = true;
      try {
        if (_targets.isEmpty) throw _Failure(409, _unavailable);
        final body = await _body(request, 7 * 1024 * 1024);
        _authorize(request);
        final generation = _key;
        var disconnected = false;
        request.response.done.then<void>(
          (_) => disconnected = true,
          onError: (Object _) => disconnected = true,
        );
        final events = await _extract(
          body,
          () => disconnected || !_enabled || generation != _key,
        );
        _authorize(request);
        return {'events': events};
      } finally {
        _extracting = false;
      }
    }
    if (path == '$_api/commit') {
      // Twenty reviewed cards can exceed the portal's 64 KiB JSON limit.
      final body = await _body(request, 512 * 1024);
      if (_writing) {
        throw const _Failure(409, 'Calendar busy. Try again shortly.');
      }
      _writing = true;
      try {
        return await _commit(request, body);
      } finally {
        _writing = false;
      }
    }
    throw const _Failure(404, 'Not found.');
  }

  Future<Map<String, dynamic>> _body(HttpRequest request, int limit) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const _Failure(415, 'Expected JSON.');
    }
    if (request.contentLength > limit) throw _large;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request.timeout(const Duration(seconds: 30))) {
      if (bytes.length + chunk.length > limit) throw _large;
      bytes.add(chunk);
    }
    try {
      final value = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // Do not echo document fragments.
    }
    throw const _Failure(400, 'Invalid JSON.');
  }

  Future<List<Map<String, dynamic>>> _extract(
    Map<String, dynamic> body,
    bool Function() cancelled,
  ) async {
    if (body['consent'] != true) {
      throw const _Failure(403, 'AI consent required.');
    }
    if (_targets.isEmpty) throw _Failure(409, _unavailable);
    if (!calendarAiAvailable(_ha)) {
      throw const _Failure(409, 'AI unavailable. Use manual entry.');
    }
    final text = body['text'] ?? '';
    final raw = body['pages'] ?? [];
    if (text is! String ||
        raw is! List ||
        text.trim().isEmpty == raw.isEmpty ||
        raw.length > 5 ||
        text.length > 32000) {
      throw const _Failure(400, 'Send text or up to five JPEG pages.');
    }
    final pages = <Uint8List>[];
    for (final page in raw) {
      pages.add(await _jpeg(page));
    }
    try {
      final events = await extractCalendarEvents(
        ha: _ha,
        config: _config,
        text: text,
        pages: pages,
        cancelled: cancelled,
      );
      final existing = _read(calendarEventsProvider).events;
      return [
        for (final event in events)
          {
            ...event,
            if (existing.any(
              (e) =>
                  e.summary.trim().toLowerCase() ==
                      event['title'].toString().trim().toLowerCase() &&
                  event['start'].toString().startsWith(formatHaDate(e.start)),
            ))
              'warning': 'Possible duplicate. ${event['warning'] ?? ''}',
          },
      ];
    } on CalendarImportAiException catch (e) {
      throw _Failure(502, e.message);
    } catch (_) {
      throw const _Failure(
        502,
        'Could not extract events. Check Home Assistant AI Task and media access or enter manually.',
      );
    }
  }

  Future<Map<String, dynamic>> _commit(
    HttpRequest request,
    Map<String, dynamic> body,
  ) async {
    final session = _authorize(request);
    final raw = body['events'];
    if (body['confirmed'] != true ||
        raw is! List ||
        raw.isEmpty ||
        raw.length > 20) {
      throw _invalid;
    }
    final events = raw.map(_Event.parse).toList();
    if (events.map((e) => e.id).toSet().length != events.length) throw _invalid;
    final target = _targets.where((s) => s.id == body['target']).firstOrNull;
    if (target == null) throw _Failure(409, _unavailable);
    final results = <Map<String, dynamic>>[];
    for (final e in events) {
      final key = '$session:${e.id}';
      if (_created.contains(key)) {
        results.add({'ok': true});
        continue;
      }
      if (!_enabled ||
          !_targets.any(
            (s) => s.id == target.id && s.entityId == target.entityId,
          )) {
        results.add({'ok': false, 'error': _unavailable});
        continue;
      }
      _authorize(request);
      final reply = await createHaCalendarEvent(
        ha: _ha,
        entityId: target.entityId,
        summary: e.title,
        start: e.start,
        end: e.end,
        allDay: e.allDay,
        location: e.location,
        description: e.description,
      );
      if (reply.success) {
        // Keep only opaque retry IDs, not documents or event details.
        if (_created.length >= 1024) _created.remove(_created.first);
        _created.add(key);
        _read(calendarRefreshTickProvider.notifier).state++;
      }
      results.add({
        'ok': reply.success,
        if (!reply.success)
          'error':
              'Check the calendar and Home Assistant connection before retrying.',
      });
    }
    return {'results': results};
  }
}

Future<Uint8List> _jpeg(dynamic encoded) async {
  const invalid = _Failure(415, 'Expected a JPEG image.');
  if (encoded is! String) throw invalid;
  if (encoded.length > 1398104) throw _large;
  final Uint8List bytes;
  try {
    bytes = base64Decode(encoded);
  } on FormatException {
    throw invalid;
  }
  if (bytes.length > 1024 * 1024) throw _large;
  if (bytes.length < 16 ||
      bytes[0] != 0xff ||
      bytes[1] != 0xd8 ||
      bytes[2] != 0xff ||
      bytes[bytes.length - 2] != 0xff ||
      bytes.last != 0xd9) {
    throw invalid;
  }
  // Read dimensions without decoding a full-size bitmap on the kiosk.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      if (descriptor.width > 2048 || descriptor.height > 2048) throw _large;
    } finally {
      descriptor.dispose();
    }
  } on _Failure {
    rethrow;
  } catch (_) {
    throw invalid;
  } finally {
    buffer.dispose();
  }
  return bytes;
}

class _Event {
  final String id, title, location, description;
  final bool allDay;
  final DateTime start, end;
  _Event(
    this.id,
    this.title,
    this.location,
    this.description,
    this.allDay,
    this.start,
    this.end,
  );

  static _Event parse(dynamic value) {
    if (value is! Map || value['allDay'] is! bool) throw _invalid;
    String field(String name, int max) {
      final s = value[name] ?? '';
      if (s is! String || s.length > max) throw _invalid;
      return s.trim();
    }

    final id = field('id', 64);
    final title = field('title', 256);
    if (title.isEmpty || !RegExp(r'^[A-Za-z0-9]{16,64}$').hasMatch(id)) {
      throw _invalid;
    }
    final allDay = value['allDay'] as bool;
    DateTime date(String key) {
      final raw = field(key, 16);
      final d = DateTime.tryParse(raw);
      if (d == null ||
          d.year < 1000 ||
          d.year > 9999 ||
          raw !=
              (allDay
                  ? formatHaDate(d)
                  : formatHaIsoDateTime(d).substring(0, 16))) {
        throw _invalid;
      }
      return d;
    }

    final start = date('start');
    final last = date('end');
    final end = allDay ? DateTime(last.year, last.month, last.day + 1) : last;
    if (!end.isAfter(start) || end.year > 9999) throw _invalid;
    return _Event(
      id,
      title,
      field('location', 512),
      field('description', 4096),
      allDay,
      start,
      end,
    );
  }
}
