import 'dart:math';

class ActivityRule {
  final String id;
  final String entityId;
  final String label;
  final String icon;

  const ActivityRule({
    required this.id,
    required this.entityId,
    required this.label,
    required this.icon,
  });

  static const icons = {
    'activity': 'Activity',
    'washer': 'Washer',
    'dryer': 'Dryer',
  };
  static final _sensor = RegExp(r'^binary_sensor\.[a-z0-9]+(?:_[a-z0-9]+)*$');

  static ActivityRule edit({
    ActivityRule? existing,
    required String entityId,
    required String label,
    required String icon,
  }) {
    entityId = entityId.trim();
    // A different sensor must not inherit the old sensor's hidden cycle.
    final id = existing != null && existing.entityId == entityId
        ? existing.id
        : _newId();
    return ActivityRule.fromJson({
      'id': id,
      'entityId': entityId,
      'label': label,
      'icon': icon,
    });
  }

  static String _newId() {
    final random = Random.secure();
    final hex = List.generate(16, (_) => random.nextInt(16).toRadixString(16));
    return 'activity:${hex.join()}';
  }

  factory ActivityRule.fromJson(Map<String, dynamic> json) {
    String field(String key) => switch (json[key]) {
      String value => value.trim(),
      _ => '',
    };
    final id = field('id');
    final entity = field('entityId');
    final label = field('label');
    final icon = field('icon');
    if (id.isEmpty) throw const FormatException('Missing activity ID.');
    if (!_sensor.hasMatch(entity)) {
      throw const FormatException('Choose a binary_sensor entity.');
    }
    if (label.isEmpty) throw const FormatException('Enter a display name.');
    if (!icons.containsKey(icon)) {
      throw const FormatException('Choose an activity icon.');
    }
    return ActivityRule(id: id, entityId: entity, label: label, icon: icon);
  }

  static List<ActivityRule> readList(Object? raw) {
    if (raw is! List) return const [];
    final rules = <ActivityRule>[];
    final ids = <String>{};
    final sensors = <String>{};
    for (final item in raw.whereType<Map<String, dynamic>>()) {
      try {
        final rule = ActivityRule.fromJson(item);
        if (ids.contains(rule.id) || sensors.contains(rule.entityId)) continue;
        ids.add(rule.id);
        sensors.add(rule.entityId);
        rules.add(rule);
      } on FormatException {
        // Ignore a bad entry without losing the rest of the kiosk settings.
        continue;
      }
    }
    return rules;
  }

  Map<String, String> toJson() => {
    'id': id,
    'entityId': entityId,
    'label': label,
    'icon': icon,
  };
}
