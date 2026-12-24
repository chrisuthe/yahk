import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/theme/yahk_colors.dart';
import 'package:yahk/plugins/framework/connection_status_card.dart';
import 'package:yahk/plugins/framework/service_link_card.dart';

void main() {
  group('formatHostLabel', () {
    test('returns host:port when URL has explicit port', () {
      expect(formatHostLabel('http://192.168.1.5:8123'), '192.168.1.5:8123');
      expect(formatHostLabel('https://immich.example:2283'), 'immich.example:2283');
      expect(formatHostLabel('mqtt://broker.local:1883'), 'broker.local:1883');
    });

    test('returns host without port when URL has no explicit port', () {
      expect(formatHostLabel('https://mealie.example'), 'mealie.example');
      expect(formatHostLabel('http://frigate.lan/api'), 'frigate.lan');
    });

    test('falls back to trimmed raw value when unparseable or hostless', () {
      expect(formatHostLabel('  192.168.1.5:1883  '), '192.168.1.5:1883');
      expect(formatHostLabel('   '), '');
    });
  });

  group('ConnectionStatusCard', () {
    Widget wrap(Widget child) => MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: child)),
        );

    testWidgets('notConfigured renders fields expanded and optional helperText',
        (tester) async {
      await tester.pumpWidget(wrap(
        const ConnectionStatusCard(
          state: ConnectionCardState.notConfigured,
          url: '',
          helperText: 'Enter credentials to get started.',
          fields: [Text('URL Field'), Text('Token Field')],
        ),
      ));

      expect(find.text('URL Field'), findsOneWidget);
      expect(find.text('Token Field'), findsOneWidget);
      expect(find.text('Enter credentials to get started.'), findsOneWidget);
      expect(find.text('Connection'), findsNothing);
      expect(find.text('Disconnect'), findsNothing);
    });

    testWidgets(
        'connected collapses fields by default and expands/hides on toggle',
        (tester) async {
      var disconnected = false;
      await tester.pumpWidget(wrap(
        ConnectionStatusCard(
          state: ConnectionCardState.connected,
          url: 'https://server.local:8123',
          fields: const [Text('URL Field'), Text('Token Field')],
          onDisconnect: () => disconnected = true,
        ),
      ));

      expect(find.text('Connected to server.local:8123'), findsOneWidget);
      expect(find.text('Connection'), findsOneWidget);
      expect(find.text('URL Field'), findsNothing);
      expect(find.text('Disconnect'), findsNothing);

      // Verify dot uses success role.
      final ctx = tester.element(find.byType(ConnectionStatusCard));
      final dots = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) =>
              c.decoration is BoxDecoration &&
              (c.decoration as BoxDecoration).shape == BoxShape.circle)
          .toList();
      expect(dots, hasLength(1));
      expect((dots.single.decoration as BoxDecoration).color,
          ctx.yahkColors.success);

      // Expand
      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      expect(find.text('Hide'), findsOneWidget);
      expect(find.text('URL Field'), findsOneWidget);
      expect(find.text('Token Field'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);

      // Hide
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();
      expect(find.text('Connection'), findsOneWidget);
      expect(find.text('URL Field'), findsNothing);

      // Expand again and tap Disconnect
      await tester.tap(find.text('Connection'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();
      expect(disconnected, isTrue);
      expect(find.text('URL Field'), findsNothing);
    });

    testWidgets('connecting shows warning dot and Connecting label',
        (tester) async {
      await tester.pumpWidget(wrap(
        const ConnectionStatusCard(
          state: ConnectionCardState.connecting,
          url: 'mqtt://broker.local:1883',
          fields: [Text('Broker Field')],
        ),
      ));

      expect(find.text('Connecting to broker.local:1883…'), findsOneWidget);
      expect(find.text('Broker Field'), findsNothing);

      final ctx = tester.element(find.byType(ConnectionStatusCard));
      final dots = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) =>
              c.decoration is BoxDecoration &&
              (c.decoration as BoxDecoration).shape == BoxShape.circle)
          .toList();
      expect((dots.single.decoration as BoxDecoration).color,
          ctx.yahkColors.warning);
    });

    testWidgets('disconnected shows danger dot and Disconnected label',
        (tester) async {
      await tester.pumpWidget(wrap(
        const ConnectionStatusCard(
          state: ConnectionCardState.disconnected,
          url: 'http://ha.local:8123',
          fields: [Text('HA Field')],
        ),
      ));

      expect(find.text('Disconnected — ha.local:8123'), findsOneWidget);
      expect(find.text('HA Field'), findsNothing);

      final ctx = tester.element(find.byType(ConnectionStatusCard));
      final dots = tester
          .widgetList<Container>(find.byType(Container))
          .where((c) =>
              c.decoration is BoxDecoration &&
              (c.decoration as BoxDecoration).shape == BoxShape.circle)
          .toList();
      expect((dots.single.decoration as BoxDecoration).color,
          ctx.yahkColors.danger);
    });
  });

  group('buildServiceLinkCardHtml & buildConnectionCardHtml', () {
    test('buildServiceLinkCardHtml collapses body when linked and keeps inputs',
        () {
      final html = buildServiceLinkCardHtml(
        idPrefix: 'ma',
        serviceName: 'Music Assistant',
        linked: true,
        currentUrl: 'http://192.168.1.5:8095',
        urlConfigPath: 'musicAssistantUrl',
        urlHtml: '<input data-config-path="musicAssistantUrl">',
        tokenHtml: '<input data-config-path="musicAssistantToken">',
        usernameLabel: 'Username',
        usernameHint: 'admin',
        manualSummary: 'Manual',
        supportsDiscover: true,
        supportsLiveStatus: true,
      );
      expect(html, contains('Connected to 192.168.1.5:8095'));
      expect(html, contains('id="ma-toggle-btn"'));
      expect(html, contains('id="ma-disconnect-btn"'));
      expect(html, contains('id="ma-conn-body" class="slc-body" style="display:none"'));
      expect(html, contains('data-config-path="musicAssistantUrl"'));
      expect(html, contains('data-config-path="musicAssistantToken"'));
      expect(html, contains("yahk.action('status')"));
      // Auto-scan is deferred when linked (only triggered on expand).
      expect(html, contains('if (open && !scanStarted) runScan();'));
    });

    test('buildConnectionCardHtml collapses when configured and expands when not',
        () {
      final collapsed = buildConnectionCardHtml(
        idPrefix: 'frigate',
        configured: true,
        currentUrl: 'http://192.168.1.5:5000',
        fieldsHtml: '<input data-config-path="frigateUrl">',
      );
      expect(collapsed, contains('Connected to 192.168.1.5:5000'));
      expect(collapsed, contains('id="frigate-toggle-btn"'));
      expect(collapsed, contains('id="frigate-disconnect-btn"'));
      expect(
        collapsed,
        contains('id="frigate-conn-body" class="slc-body" style="display:none"'),
      );
      expect(collapsed, contains('data-config-path="frigateUrl"'));

      final expanded = buildConnectionCardHtml(
        idPrefix: 'frigate',
        configured: false,
        currentUrl: '',
        fieldsHtml: '<input data-config-path="frigateUrl">',
      );
      expect(expanded, contains('Not configured'));
      expect(expanded, isNot(contains('id="frigate-toggle-btn"')));
      expect(expanded, isNot(contains('id="frigate-disconnect-btn"')));
      expect(expanded, contains('id="frigate-conn-body" class="slc-body">'));
    });
  });
}
