import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';

void main() {
  test(
    'activities are opt-in and valid unique rules survive a JSON round trip',
    () {
      expect(HubConfig.fromJson({}).activityRules, isEmpty);
      const washer = {
        'id': 'w',
        'entityId': 'binary_sensor.washer_running',
        'label': 'Washer',
        'icon': 'washer',
      };
      const dryer = {
        'id': 'd',
        'entityId': 'binary_sensor.dryer',
        'label': 'Dryer',
        'icon': 'dryer',
      };
      final config = HubConfig.fromJson({
        'activityRules': [
          {...washer, 'label': '  Washer  '},
          null,
          {...dryer, 'id': 'w'},
          {...dryer, 'entityId': washer['entityId']},
          {...dryer, 'icon': 'other'},
          {...dryer, 'entityId': 'sensor.power'},
          {...dryer, 'label': ' '},
          {...dryer, 'id': 1},
          dryer,
        ],
      }).copyWith(haUrl: 'http://ha.local');
      final restored = HubConfig.fromJson(jsonDecode(jsonEncode(config)));
      expect(restored.toJson()['activityRules'], [washer, dryer]);
    },
  );
}
