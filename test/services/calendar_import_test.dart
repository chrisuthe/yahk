import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/modules/calendar/calendar_providers.dart';
import 'package:yahk/modules/calendar/models.dart';
import 'package:yahk/services/calendar_import.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/home_assistant_service.dart';
import 'package:yahk/services/local_api_server.dart';

class _Config extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

class _Ha extends HomeAssistantService {
  @override
  bool isConnected = true;
  bool writable = true;
  final calls = <Map<String, dynamic>>[];

  @override
  Map<String, HaEntity> get entities => {
    for (final id in ['calendar.family', 'ai_task.fixture'])
      id: HaEntity(
        entityId: id,
        state: 'off',
        lastChanged: DateTime(2026),
        attributes: {'supported_features': writable ? 3 : 0},
      ),
  };

  @override
  Future<HaReply> request(Map<String, dynamic> message) async {
    calls.add(message);
    return calls.length == 2
        ? const HaReply.error('failed', 'private HA error')
        : const HaReply.ok(null);
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  const api = '/api/calendar-import';
  const family = CalendarSource(
    id: 'family',
    kind: CalendarSourceKind.ha,
    entityId: 'calendar.family',
    name: 'Family',
  );
  const picnic = {
    'id': '123456789abcdef0',
    'title': 'Picnic',
    'allDay': true,
    'start': '2027-02-28',
    'end': '2027-02-28',
  };
  const fair = {
    'id': '123456789abcdef1',
    'title': 'Fair',
    'allDay': false,
    'start': '2027-03-01T10:00',
    'end': '2027-03-01T11:00',
  };
  const batch = {
    'confirmed': true,
    'target': 'family',
    'events': [picnic, fair],
  };
  late LocalApiServer server;
  late ProviderContainer container;
  late _Config config;
  late _Ha ha;
  late HttpClient client;
  late int port;
  late DateTime now;
  Cookie? cookie;

  setUp(() async {
    cookie = null;
    now = DateTime(2026, 12, 1);
    config = _Config();
    await config.update(
      (c) => c.copyWith(
        apiKey: 'admin-only',
        haToken: 'never-show',
        timezone: 'America/Chicago',
        calendarImportEnabled: true,
        calendarSources: const [
          family,
          CalendarSource(
            id: 'feed',
            kind: CalendarSourceKind.ics,
            url: 'private',
          ),
        ],
      ),
    );
    ha = _Ha();
    container = ProviderContainer(
      overrides: [
        hubConfigProvider.overrideWith((ref) => config),
        homeAssistantServiceProvider.overrideWithValue(ha),
        calendarEventsProvider.overrideWithValue(
          MergedEvents(
            events: [
              CalendarEvent(
                sourceId: 'family',
                summary: 'Picnic',
                allDay: true,
                start: DateTime(2027, 2, 28),
                end: DateTime(2027, 3, 1),
              ),
            ],
          ),
        ),
        calendarImportProvider.overrideWith(
          (ref) => CalendarImport(ref.read, now: () => now),
        ),
      ],
    );
    final display = DisplayModeService();
    server = LocalApiServer(
      displayModeService: display,
      configNotifier: config,
      readProvider: container.read,
    );
    port = await server.start(port: 0);
    client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.stop();
      display.dispose();
      container.dispose();
      ha.dispose();
    });
  });

  Future<Map<String, dynamic>> send(
    String path, {
    Object? body,
    int status = 200,
    bool admin = false,
  }) async {
    final req = await client.open(
      body == null ? 'GET' : 'POST',
      '127.0.0.1',
      port,
      path,
    );
    if (cookie != null) req.cookies.add(cookie!);
    if (admin) req.headers.set('Authorization', 'Bearer admin-only');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    expect(res.statusCode, status, reason: text);
    if (res.cookies.isNotEmpty) cookie = res.cookies.single;
    expect(text, isNot(contains(config.current.calendarImportGeneration)));
    expect(text, isNot(contains('never-show')));
    return jsonDecode(text) as Map<String, dynamic>;
  }

  String issue() => container.read(calendarImportProvider).issueCode();
  Future<void> pair() async {
    await send('$api/pair', body: {'code': issue()});
  }

  test('bookmark and PDF modules load before pairing without config', () async {
    for (final suffix in ['', '/pdf.mjs', '/pdf.worker.mjs']) {
      final req = await client.get(
        '127.0.0.1',
        port,
        '/calendar/import$suffix',
      );
      final res = await req.close();
      expect(res.statusCode, 200);
      expect(
        res.headers.contentType?.mimeType,
        suffix.isEmpty ? 'text/html' : 'text/javascript',
      );
      final body = await utf8.decoder.bind(res).join();
      expect(body, isNotEmpty);
      expect(body, isNot(contains(config.current.calendarImportGeneration)));
      expect(body, isNot(contains('admin-only')));
    }
  });

  test('one use, expiry, bookmark return and separate admin access', () async {
    await send('$api/extract', body: {}, status: 401, admin: true);
    await send('$api/commit', body: batch, status: 401);
    final old = issue();
    now = now.add(const Duration(minutes: 5));
    await send('$api/pair', body: {'code': old}, status: 401);
    final code = issue();
    await send('$api/pair', body: {'code': code});
    expect(cookie!.httpOnly, isTrue);
    expect(cookie!.sameSite, SameSite.strict);
    expect(cookie!.path, api);
    await send('$api/pair', body: {'code': code}, status: 401);
    await send('/api/session/key', status: 401);
    await send('/api/config', status: 401);
    now = now.add(const Duration(days: 29));
    container.invalidate(calendarImportProvider);
    final status = await send('$api/status');
    expect(status['targets'], [
      {'id': 'family', 'name': 'Family'},
    ]);
    expect(status['timezone'], 'America/Chicago');
    now = now.add(const Duration(days: 1));
    await send('$api/status', status: 401);
    expect(ha.calls, isEmpty);
  });

  test(
    'portal revokes pending codes and phones, including across disable',
    () async {
      await pair();
      final pending = issue();
      await send('/api/config', admin: true);
      await send(
        '/api/config',
        admin: true,
        body: {'calendarImportRevoke': true},
      );
      await send('$api/status', status: 401);
      await send('$api/pair', body: {'code': pending}, status: 401);
      await pair();
      for (final enabled in [false, true]) {
        await send(
          '/api/config',
          admin: true,
          body: {'calendarImportEnabled': enabled},
        );
        await send('$api/status', status: 401);
      }
      await pair();
      await send('$api/status');
    },
  );

  test('offline and stale destinations block extraction and writes', () async {
    await pair();
    ha.isConnected = false;
    expect((await send('$api/status'))['message'], contains('Reconnect'));
    await send('$api/extract', body: {}, status: 409);
    ha.isConnected = true;
    await send('$api/commit', body: {...batch, 'target': 'feed'}, status: 409);
    ha.writable = false;
    expect((await send('$api/status'))['message'], contains('writable'));
    await send('$api/commit', body: batch, status: 409);
    expect(ha.calls, isEmpty);
  });

  test('consent, page, type and byte limits before staging', () async {
    await pair();
    await send('$api/extract', body: {'text': 'private'}, status: 403);
    await send(
      '$api/extract',
      body: {'consent': true, 'pages': List.filled(6, '')},
      status: 400,
    );
    await send(
      '$api/extract',
      body: {
        'consent': true,
        'pages': ['JVBERi0='],
      },
      status: 415,
    );
    await send(
      '$api/extract',
      body: {
        'consent': true,
        'pages': ['a' * 1400000],
      },
      status: 413,
    );
    await send('$api/commit', body: {'text': 'a' * 530000}, status: 413);
    expect(ha.calls, isEmpty);
  });

  test(
    'consented text returns a duplicate warning without creating events',
    () async {
      final fixture = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => fixture.close(force: true));
      fixture.listen((request) async {
        await request.drain<void>();
        final event = Map<String, dynamic>.from(picnic)..remove('id');
        event.addAll({
          'location': '',
          'description': '',
          'warning': 'Check year',
        });
        request.response.write(
          jsonEncode({
            'service_response': {
              'data': {
                'events': [event],
              },
            },
          }),
        );
        await request.response.close();
      });
      await config.update(
        (c) => c.copyWith(haUrl: 'http://127.0.0.1:${fixture.port}'),
      );
      await pair();
      final response = await send(
        '$api/extract',
        body: {'consent': true, 'text': 'Picnic Feb 28'},
      );
      expect(
        response['events'].single['warning'],
        'Possible duplicate. Check year',
      );
      expect(ha.calls, isEmpty);
    },
  );

  test('validates entire selection before creating anything', () async {
    await pair();
    await send(
      '$api/commit',
      body: {...batch, 'confirmed': false},
      status: 400,
    );
    for (final invalid in [
      {...fair, 'title': ' '},
      {...fair, 'end': fair['start']},
      {...fair, 'start': '2027-02-29T10:00'},
      {...fair, 'allDay': true},
      picnic,
    ]) {
      await send(
        '$api/commit',
        body: {
          ...batch,
          'events': [picnic, invalid],
        },
        status: 400,
      );
    }
    expect(ha.calls, isEmpty);
  });

  test(
    'exclusive end, mixed results, retry skips successful IDs and refreshes',
    () async {
      await pair();
      final results = (await send('$api/commit', body: batch))['results'];
      expect(results.first['ok'], true);
      expect(results.last['ok'], false);
      expect(results.last['error'], isNot(contains('private')));
      expect(ha.calls.first['target'], {'entity_id': 'calendar.family'});
      expect(ha.calls.first['service_data']['end_date'], '2027-03-01');
      expect(container.read(calendarRefreshTickProvider), 1);
      await send('$api/commit', body: batch);
      expect(ha.calls.length, 3);
      expect(ha.calls.last['service_data']['summary'], 'Fair');
      expect(container.read(calendarRefreshTickProvider), 2);
    },
  );
}
