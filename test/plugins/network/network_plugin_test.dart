import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/framework/web_context.dart';
import 'package:yahk/plugins/yahk_plugin.dart';
import 'package:yahk/plugins/network/network_plugin.dart';
import 'package:yahk/services/hostname_service.dart';
import 'package:yahk/services/local_api_server.dart';
import 'package:yahk/services/wifi_service.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// A device named [name] (null: none). A successful helper run renames it.
HostnameService _hostnames(
  List<List<String>> calls, {
  String? name = 'yahk-3f9a',
  bool isLinux = true,
  bool helper = true,
}) {
  var current = name;
  return HostnameService(
    hostname: () => current ?? '',
    isLinux: isLinux,
    readFile: (_) => null,
    isAndroid: false,
    fileExists: (_) => helper,
    runProcess: (exe, args) async {
      calls.add([exe, ...args]);
      current = args.last;
      return ProcessResult(0, 0, '', '');
    },
  );
}

Widget _panel(HostnameService hostnames, {String? ip = '192.168.1.50'}) =>
    ProviderScope(
      overrides: [
        deviceIpProvider.overrideWith((ref) async => ip),
        webPinProvider.overrideWithValue('1234'),
        hostnameServiceProvider.overrideWithValue(hostnames),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Consumer(
              builder: (context, ref, _) =>
                  NetworkPlugin().buildSettingsWidget(ref),
            ),
          ),
        ),
      ),
    );

void main() {
  group('NetworkPlugin', () {
    test('id, name, category, and order are correct', () {
      final p = NetworkPlugin();
      expect(p.id, 'yahk.network');
      expect(p.name, 'Network');
      expect(p.category, PluginCategory.device);
      expect(p.order, 60);
      expect(p.isCommunity, isFalse);
    });

    test('statusFor always returns configured', () {
      final p = NetworkPlugin();
      expect(p.statusFor(const HubConfig()), PluginConfigStatus.configured);
    });

    test('pageScreen is null', () {
      final p = NetworkPlugin();
      expect(p.pageScreen, isNull);
    });

    test('buildSettingsHtml emits WiFi scan UI', () {
      final p = NetworkPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.network',
      ));
      expect(html, contains('Scan for networks'));
      expect(html, contains('/api/wifi/scan'));
      expect(html, contains('/api/wifi/connect'));
    });

    test('buildSettingsHtml asks the hostname route for the device name', () {
      for (final managed in [false, true]) {
        debugWifiManagedBySystemOverride = managed;
        final html = NetworkPlugin().buildSettingsHtml(const WebContext(
          config: HubConfig(),
          apiBearerToken: 'auth',
          pluginActionPrefix: '/api/plugin/yahk.network',
        ));
        expect(html, contains('id="device-name"'), reason: '$managed');
        expect(html, contains("'/hostname'"), reason: '$managed');
        expect(html, isNot(contains('innerHTML')), reason: '$managed');
      }
      debugWifiManagedBySystemOverride = null;
    });

    test('buildSettingsHtml drops the scan UI when the OS owns Wi-Fi', () {
      debugWifiManagedBySystemOverride = true;
      addTearDown(() => debugWifiManagedBySystemOverride = null);
      final html = NetworkPlugin().buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.network',
      ));
      expect(html, contains('Wi-Fi is managed by Android'));
      expect(html, isNot(contains('Scan for networks')));
      expect(html, isNot(contains('/api/wifi/')));
    });

    test('buildSettingsHtml omits PIN display on web', () {
      final p = NetworkPlugin();
      final html = p.buildSettingsHtml(const WebContext(
        config: HubConfig(),
        apiBearerToken: 'auth',
        pluginActionPrefix: '/api/plugin/yahk.network',
      ));
      // PIN is only shown on-device; the web HTML must not leak it.
      expect(html, isNot(contains('Web Portal PIN')));
    });

    testWidgets(
      'buildSettingsWidget shows both URLs and a QR code',
      (tester) async {
        await tester.pumpWidget(_panel(_hostnames([])));
        // Let the deviceIpProvider future resolve.
        await tester.pumpAndSettle();

        expect(find.text('http://192.168.1.50:8090'), findsOneWidget);
        expect(find.text('http://yahk-3f9a.local:8090'), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);
        expect(find.text('Device name'), findsOneWidget);
      },
    );

    testWidgets(
      'buildSettingsWidget omits the .local URL and the tile with no hostname',
      (tester) async {
        await tester.pumpWidget(_panel(_hostnames([], name: 'localhost')));
        await tester.pumpAndSettle();

        expect(find.text('http://192.168.1.50:8090'), findsOneWidget);
        expect(find.textContaining('.local'), findsNothing);
        expect(find.text('Device name'), findsNothing);
        expect(find.byType(QrImageView), findsOneWidget);
      },
    );

    testWidgets(
      'buildSettingsWidget drops the QR code when there is no address at all',
      (tester) async {
        await tester.pumpWidget(_panel(_hostnames([], name: null), ip: null));
        await tester.pumpAndSettle();

        expect(find.byType(QrImageView), findsNothing);
        expect(find.text('No network address yet'), findsOneWidget);
      },
    );

    testWidgets(
      'Device name renames through the helper and refreshes the URL',
      (tester) async {
        final calls = <List<String>>[];
        await tester.pumpWidget(_panel(_hostnames(calls)));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Rename'));
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();

        // Invalid input: an error, and the helper is never run.
        await tester.enterText(
            find.byKey(const ValueKey('device-name')), 'my kitchen');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Use letters, digits and hyphens'),
            findsOneWidget);
        expect(calls, isEmpty);

        await tester.enterText(
            find.byKey(const ValueKey('device-name')), 'Kitchen');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(calls, [
          ['sudo', '-n', kHostnameHelper, 'kitchen'],
        ]);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('http://kitchen.local:8090'), findsOneWidget);
        expect(find.text('http://yahk-3f9a.local:8090'), findsNothing);
      },
    );

    testWidgets(
      'Device name is read-only with a hint when the helper is missing',
      (tester) async {
        await tester.pumpWidget(_panel(_hostnames([], helper: false)));
        await tester.pumpAndSettle();

        expect(find.text('Device name'), findsOneWidget);
        expect(find.text('yahk-3f9a'), findsOneWidget);
        expect(find.text('Rename'), findsNothing);
        expect(find.textContaining('hostname helper'), findsOneWidget);
      },
    );

    testWidgets(
      'Device name is read-only without a hint off Linux',
      (tester) async {
        await tester.pumpWidget(
            _panel(_hostnames([], isLinux: false, helper: false)));
        await tester.pumpAndSettle();

        expect(find.text('Device name'), findsOneWidget);
        expect(find.text('Rename'), findsNothing);
        expect(find.textContaining('hostname helper'), findsNothing);
      },
    );
  
    testWidgets(
      'buildSettingsWidget opens the system Wi-Fi page when the OS owns Wi-Fi',
      (tester) async {
        debugWifiManagedBySystemOverride = true;
        addTearDown(() => debugWifiManagedBySystemOverride = null);
        const channel = MethodChannel('io.yahk.app/wifi');
        final calls = <String>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceIpProvider.overrideWith((ref) async => '192.168.1.50'),
              webPinProvider.overrideWithValue('1234'),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) =>
                      NetworkPlugin().buildSettingsWidget(ref),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Android Wi-Fi settings'));
        await tester.pump();
        expect(calls, ['openSettings']);
      },
    );
  });
}
