import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/plugins/home_assistant/home_assistant_plugin.dart';

class _MemoryConfig extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}

void main() {
  testWidgets('device editor validates and saves a running sensor', (
    tester,
  ) async {
    final config = _MemoryConfig();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hubConfigProvider.overrideWith((ref) => config)],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Consumer(
                builder: (_, ref, _) =>
                    HomeAssistantPlugin().buildSettingsWidget(ref),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await tap(find.text('Add activity'));
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, 'sensor.power');
    await tester.enterText(fields.last, ' Washer ');
    await tap(find.text('Save'));
    expect(find.text('Choose a binary_sensor entity.'), findsOneWidget);
    expect(config.current.activityRules, isEmpty);
    await tester.enterText(fields.first, 'binary_sensor.laundry');
    await tap(find.text('Activity').last);
    await tap(find.text('Washer').last);
    await tap(find.text('Save'));
    final rule = config.current.activityRules.single;
    expect(rule.label, 'Washer');
    expect(rule.icon, 'washer');
    expect(rule.entityId, 'binary_sensor.laundry');
    await tap(find.byTooltip('Edit Washer'));
    await tester.enterText(fields.last, 'Laundry');
    await tap(find.text('Save'));
    expect(config.current.activityRules.single.id, rule.id);
    await tap(find.byTooltip('Remove Laundry'));
    expect(config.current.activityRules, isEmpty);
  });
}
