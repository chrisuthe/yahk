import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/home_assistant/home_assistant_plugin.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/home_assistant_service.dart';
import 'package:yahk/services/local_api_server.dart';

/// End-to-end coverage for the Home Assistant plugin's pinned-device routes,
/// driven through the full [LocalApiServer] HTTP stack. The HA service is
/// overridden with a fresh (entity-less) instance — that is enough to prove the
/// `readProvider` bridge reaches the live service and the response shape is
/// correct; the entity-shaping itself is unit-tested in
/// `home_assistant_plugin_test.dart`.
void main() {
  group('HomeAssistantPlugin routes', () {
    late ProviderContainer container;
    late DisplayModeService displayService;
    late HubConfigNotifier configNotifier;
    late LocalApiServer server;
    late int port;
    const testApiKey = 'test-api-key-12345';
    const authHeaders = {'Authorization': 'Bearer $testApiKey'};

    Future<HttpClientResponse> get(String path,
        {Map<String, String>? headers}) async {
      final client = HttpClient();
      final request = await client.get('localhost', port, path);
      headers?.forEach((k, v) => request.headers.add(k, v));
      return request.close();
    }

    Future<HttpClientResponse> post(String path,
        {required String body, Map<String, String>? headers}) async {
      final client = HttpClient();
      final request = await client.post('localhost', port, path);
      request.headers.contentType = ContentType.json;
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      headers?.forEach((k, v) => request.headers.add(k, v));
      request.add(bytes);
      return request.close();
    }

    Future<Map<String, dynamic>> readJson(HttpClientResponse response) async {
      final text = await response.transform(utf8.decoder).join();
      return jsonDecode(text) as Map<String, dynamic>;
    }

    setUp(() async {
      container = ProviderContainer(overrides: [
        homeAssistantServiceProvider.overrideWithValue(HomeAssistantService()),
      ]);
      displayService = DisplayModeService();
      configNotifier = _MemoryHubConfigNotifier();
      configNotifier.state = const HubConfig(
        apiKey: testApiKey,
        pinnedEntityIds: ['light.kitchen'],
      );
      server = LocalApiServer(
        displayModeService: displayService,
        configNotifier: configNotifier,
        readProvider: container.read,
        plugins: [HomeAssistantPlugin()],
      );
      port = await server.start(port: 0);
    });

    tearDown(() async {
      await server.stop();
      displayService.dispose();
      container.dispose();
    });

    test('GET status reports live HA connection state', () async {
      final r = await get('/api/plugin/yahk.ha/status', headers: authHeaders);
      expect(r.statusCode, 200);
      final json = await readJson(r);
      expect(json['state'], 'disconnected');
    });

    test('GET entities reaches the HA service and echoes pinned ids', () async {
      final r = await get('/api/plugin/yahk.ha/entities',
          headers: authHeaders);
      expect(r.statusCode, 200);
      final json = await readJson(r);
      // No entities seeded on the overridden service, so the list is empty —
      // proving the route reached the real provider without throwing.
      expect(json['entities'], isEmpty);
      expect(json['pinned'], ['light.kitchen']);
    });

    test('POST pinned persists the selected ids into pinnedEntityIds',
        () async {
      final r = await post('/api/plugin/yahk.ha/pinned',
          body: jsonEncode({
            'ids': ['light.kitchen', 'switch.lamp'],
          }),
          headers: authHeaders);
      expect(r.statusCode, 200);
      expect(configNotifier.state.pinnedEntityIds,
          ['light.kitchen', 'switch.lamp']);
      final json = await readJson(r);
      expect(json['status'], 'saved');
      expect(json['count'], 2);
    });

    test('POST pinned with no ids clears the selection', () async {
      final r = await post('/api/plugin/yahk.ha/pinned',
          body: jsonEncode({'ids': <String>[]}), headers: authHeaders);
      expect(r.statusCode, 200);
      expect(configNotifier.state.pinnedEntityIds, isEmpty);
    });

    test(
      'activities validate edits and own IDs across order, rename and rebind',
      () async {
        const path = '/api/plugin/yahk.ha/activities';
        Future<List<dynamic>> change(
          Map<String, dynamic> body, {
          int status = 200,
        }) async {
          final response = await post(
            path,
            body: jsonEncode(body),
            headers: authHeaders,
          );
          final json = jsonDecode(
            await response.transform(utf8.decoder).join(),
          );
          expect(response.statusCode, status, reason: '$json');
          return status == 200 ? json as List : [];
        }

        const washer = {
          'action': 'save',
          'entityId': ' binary_sensor.washer ',
          'label': ' Washer ',
          'icon': 'washer',
        };
        final first = (await change(washer)).single;
        expect(first['label'], 'Washer');
        expect(first['entityId'], 'binary_sensor.washer');
        final id = first['id'];
        await change(washer, status: 400);
        await change({...washer, 'id': id, 'label': ' '}, status: 400);
        await change({
          ...washer,
          'id': id,
          'entityId': 'sensor.power',
        }, status: 400);
        await change({...washer, 'id': id, 'icon': 'bogus'}, status: 400);
        await change({...washer, 'id': 'invented'}, status: 400);
        final two = await change({
          'action': 'save',
          'entityId': 'binary_sensor.dryer',
          'label': 'Dryer',
          'icon': 'dryer',
        });
        expect(two.first, first);
        final moved = await change({'action': 'down', 'id': id});
        expect(moved, two.reversed.toList());
        final renamed = await change({...washer, 'id': id, 'label': 'Laundry'});
        expect(renamed.last['id'], id);
        final rebound = await change({
          ...washer,
          'id': id,
          'entityId': 'binary_sensor.new',
        });
        expect(rebound.last['id'], isNot(id));
        await change({'action': 'remove', 'id': id}, status: 400);
        await change({'action': 'remove', 'id': rebound.last['id']});
        final response = await get(path, headers: authHeaders);
        expect(jsonDecode(await response.transform(utf8.decoder).join()), [
          two.last,
        ]);
        expect(configNotifier.current.activityRules.single.id, two.last['id']);
      },
    );
  });
}

/// [HubConfigNotifier] that skips disk persistence so tests can call [update]
/// without the Flutter binding or path_provider.
class _MemoryHubConfigNotifier extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}
