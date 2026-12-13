import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/network/network_plugin.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/hostname_service.dart';
import 'package:yahk/services/local_api_server.dart';

// Kept apart from network_plugin_test.dart: a file with testWidgets installs
// the binding's HttpClient stub, which answers every request with a 400.

class _MemoryConfigNotifier extends HubConfigNotifier {
  _MemoryConfigNotifier(HubConfig config) {
    state = config;
  }

  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

void main() {
  group('NetworkPlugin hostname routes', () {
    late ProviderContainer container;
    late DisplayModeService displayService;
    late LocalApiServer server;
    late int port;
    late List<List<String>> calls;
    const apiKey = 'test-api-key-12345';

    /// A device named [name]; [helper] says whether the rename helper is
    /// installed. A successful helper run renames it.
    Future<void> startWith({
      String name = 'yahk-3f9a',
      bool isLinux = true,
      bool helper = true,
      int exitCode = 0,
    }) async {
      calls = [];
      var current = name;
      container = ProviderContainer(overrides: [
        hostnameServiceProvider.overrideWithValue(HostnameService(
          hostname: () => current,
          isLinux: isLinux,
          readFile: (_) => null,
          isAndroid: false,
          fileExists: (_) => helper,
          runProcess: (exe, args) async {
            calls.add([exe, ...args]);
            if (exitCode == 0) current = args.last;
            return ProcessResult(0, exitCode, '', 'helper said no');
          },
        )),
      ]);
      displayService = DisplayModeService();
      server = LocalApiServer(
        displayModeService: displayService,
        configNotifier: _MemoryConfigNotifier(const HubConfig(apiKey: apiKey)),
        readProvider: container.read,
        plugins: [NetworkPlugin()],
      );
      port = await server.start(port: 0);
    }

    Future<(int, Map<String, dynamic>)> call(String method,
        [Object? body]) async {
      final client = HttpClient();
      final request = await client.open(
          method, 'localhost', port, '/api/plugin/yahk.network/hostname');
      request.headers.add('Authorization', 'Bearer $apiKey');
      if (method == 'POST') {
        request.headers.contentType = ContentType.json;
        // A length, as a browser's fetch sends: the server reads no body
        // from a chunked request.
        final bytes = utf8.encode(jsonEncode(body ?? {}));
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      client.close();
      return (response.statusCode, jsonDecode(text) as Map<String, dynamic>);
    }

    tearDown(() async {
      await server.stop();
      displayService.dispose();
      container.dispose();
    });

    test('GET reports the name and whether it can be renamed', () async {
      await startWith();
      final (status, body) = await call('GET');
      expect(status, 200);
      expect(body,
          {'hostname': 'yahk-3f9a', 'canRename': true, 'isLinux': true});
    });

    test('POST renames through the helper', () async {
      await startWith();
      final (status, body) = await call('POST', {'name': 'Kitchen'});
      expect(status, 200);
      expect(body, {
        'hostname': 'kitchen',
        'url': 'http://kitchen.local:8090',
      });
      expect(calls, [
        ['sudo', '-n', kHostnameHelper, 'kitchen'],
      ]);
    });

    test('POST is refused without the helper', () async {
      await startWith(helper: false);
      final (status, body) = await call('POST', {'name': 'kitchen'});
      expect(status, 409);
      expect(body['error'], contains('not available'));
      expect(calls, isEmpty);
    });

    test('POST is refused off Linux', () async {
      await startWith(isLinux: false);
      final (status, _) = await call('POST', {'name': 'kitchen'});
      expect(status, 409);
      expect(calls, isEmpty);
    });

    test('POST rejects an invalid or missing name', () async {
      await startWith();
      for (final body in [
        {'name': '--help'},
        {'name': 'kitchen.local'},
        {'name': 'a b'},
        {'name': ''},
        {'name': 42},
        <String, Object>{},
      ]) {
        final (status, _) = await call('POST', body);
        expect(status, 400, reason: '$body');
      }
      expect(calls, isEmpty);
    });

    test('POST reports a helper failure', () async {
      await startWith(exitCode: 1);
      final (status, body) = await call('POST', {'name': 'kitchen'});
      expect(status, 500);
      expect(body['error'], 'helper said no');
    });
  });
}
