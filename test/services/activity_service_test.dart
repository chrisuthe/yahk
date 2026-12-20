import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:yahk/config/activity_rule.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/services/activity_service.dart';
import 'package:yahk/services/home_assistant_service.dart';

import 'home_assistant_service_test.dart' show FakeWebSocketChannel;

const washer = ActivityRule(
  id: 'w',
  entityId: 'binary_sensor.washer',
  label: 'Washer',
  icon: 'washer',
);
const dryer = ActivityRule(
  id: 'd',
  entityId: 'binary_sensor.dryer',
  label: 'Dryer',
  icon: 'dryer',
);

class _Store extends ActivityStore {
  String? data;
  bool fail = false;
  Completer<void>? writing;

  @override
  Future<String?> read() async => data;

  @override
  Future<void> write(String data) async {
    if (fail) throw Exception('disk full');
    await writing?.future;
    this.data = data;
  }
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final Directory directory;
  _Paths(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory.path;
}

Map<String, dynamic> state(ActivityRule rule, String value, int minute) {
  final time = DateTime.utc(2026, 1, 1, 8, minute).toIso8601String();
  return {
    'entity_id': rule.entityId,
    'state': value,
    'last_changed': time,
    'last_updated': time,
  };
}

class _Rig {
  final FakeAsync clock;
  final store = _Store();
  var channel = FakeWebSocketChannel();
  late final ha = HomeAssistantService.withChannel(channel);
  late ActivityService service;
  _Rig(this.clock) {
    start();
    connect();
  }

  void start() {
    service = ActivityService(store)..configure(ha, 'home', [washer, dryer]);
    clock.flushMicrotasks();
  }

  void connect() {
    ha.connect('token');
    send({'type': 'auth_ok'});
  }

  void send(Map<String, dynamic> data) {
    channel.simulateMessage(data);
    clock.flushMicrotasks();
  }

  List<int> get requests => [
    for (final msg in channel.sentMessages.map(jsonDecode))
      if (msg['type'] == 'get_states') msg['id'] as int,
  ];

  void snapshot(List<Map>? states, {int? id}) => send({
    'type': 'result',
    'id': id ?? requests.last,
    'success': states != null,
    'result': states,
  });

  void event(ActivityRule rule, String? value, int minute) => send({
    'type': 'event',
    'event': {
      'event_type': 'state_changed',
      'data': {
        'entity_id': rule.entityId,
        'new_state': value == null ? null : state(rule, value, minute),
      },
    },
  });

  List<String> get names => service.visible.map((e) => e.rule.label).toList();

  void hide(RunningActivity item, {bool success = true}) {
    bool? result;
    service.hide(item).then((v) => result = v);
    clock.flushMicrotasks();
    expect(result, success);
  }

  void dispose() {
    service.dispose();
    ha.dispose();
    channel.close();
    clock.flushMicrotasks();
  }
}

void main() {
  test('app tracks edits and persists hides without Home mounted', () async {
    final dir = await Directory.systemTemp.createTemp('yahk_cycles_');
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir);
    addTearDown(() async {
      PathProviderPlatform.instance = original;
      await dir.delete(recursive: true);
    });
    final channel = FakeWebSocketChannel();
    final ha = HomeAssistantService.withChannel(channel)..connect('token');
    addTearDown(ha.dispose);
    final container = ProviderContainer(
      overrides: [homeAssistantServiceProvider.overrideWithValue(ha)],
    );
    addTearDown(container.dispose);
    final service = container.read(activityServiceProvider);
    final config = container.read(hubConfigProvider.notifier);
    await config.update((c) => c.copyWith(activityRules: [washer]));
    await container.pump();
    channel.simulateMessage({'type': 'auth_ok'});
    await Future<void>.delayed(Duration.zero);
    final visible = Completer<void>();
    service.addListener(() {
      if (service.visible.isNotEmpty) visible.complete();
    });
    channel.simulateMessage({
      'type': 'result',
      'id': jsonDecode(channel.sentMessages.last)['id'],
      'success': true,
      'result': [state(washer, 'on', 1)],
    });
    await visible.future.timeout(const Duration(seconds: 3));
    final item = service.visible.single;
    expect(await service.hide(item), isTrue);
    final persisted = jsonDecode((await ActivityStore().read())!) as Map;
    expect(persisted.values.single['hidden'], isTrue);
    await config.update((c) => c.copyWith(activityRules: []));
    await container.pump();
    // Queue behind the configuration write, just as a delayed tap would.
    await service.hide(item);
    expect(await ActivityStore().read(), '{}');
  });

  void replay(String name, void Function(_Rig) run) {
    test(
      name,
      () => fakeAsync((clock) {
        final rig = _Rig(clock);
        try {
          run(rig);
        } finally {
          rig.dispose();
        }
      }),
    );
  }

  replay('two loads, duplicate reports, failed hide, clear and stale tap', (r) {
    r.snapshot([state(washer, 'on', 0)]);
    final first = r.service.visible.single;
    for (var i = 0; i <= 120; ++i) {
      r.event(washer, 'on', i);
    }
    r.event(dryer, 'on', 120);
    expect(r.names, ['Washer', 'Dryer']);
    r.store.fail = true;
    r.hide(first, success: false);
    expect(r.names, ['Washer', 'Dryer']);
    r.store.fail = false;
    r.hide(first);
    r.event(washer, 'unavailable', 121);
    r.event(washer, 'on', 122);
    expect(r.names, ['Dryer']);
    r.event(dryer, 'off', 123);
    expect(r.names, isEmpty);
    r.event(washer, 'off', 124);
    r.event(washer, 'on', 125);
    r.hide(first);
    r.event(washer, 'off', 124);
    expect(r.names, ['Washer']);
    expect(r.channel.sentMessages, hasLength(2));
  });

  replay('malformed reports cannot clear a cycle; ordering uses last_updated', (
    r,
  ) {
    r.snapshot([state(washer, 'on', 1)]);
    final load = r.service.visible.single;
    r.ha.refreshStates();
    r.snapshot([
      {...state(washer, 'off', 2), 'last_updated': 'invalid'},
    ]);
    expect(r.names, isEmpty);
    r.ha.refreshStates();
    r.snapshot([
      {
        ...state(washer, 'on', 5),
        'last_changed': state(washer, 'on', 1)['last_changed'],
      },
    ]);
    r.event(washer, 'off', 3);
    expect(r.service.visible.single.generation, load.generation);
    r.hide(load);
    r.event(washer, null, 6);
    r.event(washer, 'on', 7);
    expect(r.names, isEmpty);
  });

  replay('a pending hide waits for disk and cannot overtake the next load', (
    r,
  ) {
    r.snapshot([state(washer, 'on', 0)]);
    final item = r.service.visible.single;
    r.store.writing = Completer<void>();
    bool? hidden;
    r.service.hide(item).then((ok) => hidden = ok);
    r.event(washer, 'off', 1);
    r.event(washer, 'on', 2);
    expect(hidden, isNull);
    expect(r.service.visible.single.generation, item.generation);
    r.store.writing!.complete();
    r.clock.flushMicrotasks();
    expect(hidden, isTrue);
    expect(r.service.visible.single.generation, isNot(item.generation));
  });

  replay(
    'restart needs confirmation, unseen cycles stay hidden until a real off',
    (r) {
      r.snapshot([state(washer, 'on', 1), state(dryer, 'on', 1)]);
      r.hide(r.service.visible.first);
      r.service.dispose();
      r.start();
      expect(r.names, isEmpty);
      r.snapshot([state(washer, 'on', 300), state(dryer, 'on', 300)]);
      expect(r.names, ['Dryer']);
      r.event(washer, 'off', 301);
      r.service.dispose();
      r.start();
      r.snapshot([state(washer, 'on', 302)]);
      expect(r.names, ['Washer']);
    },
  );

  replay(
    'reconnect ignores old reply and reconciles buffered edges before publishing',
    (r) {
      r.snapshot([state(washer, 'on', 1), state(dryer, 'on', 1)]);
      r.hide(r.service.visible.first);
      r.ha.refreshStates();
      final old = r.requests.last;
      r.channel.close();
      r.clock.flushMicrotasks();
      expect(r.names, isEmpty);
      r.channel = FakeWebSocketChannel();
      r.ha.replaceChannel(r.channel);
      r.connect();
      r.snapshot([state(dryer, 'on', 3)], id: old);
      r.event(washer, 'on', 5);
      r.event(washer, 'off', 3);
      expect(r.names, isEmpty);
      final updates = <List<String>>[];
      r.service.addListener(() => updates.add(r.names));
      r.snapshot([state(washer, 'off', 4), state(dryer, 'on', 2)]);
      expect(updates, [
        ['Washer', 'Dryer'],
      ]);
      r.event(dryer, null, 6);
      expect(r.names, ['Washer']);
      r.event(washer, 'unknown', 7);
      expect(r.names, isEmpty);
    },
  );

  replay(
    'absence, missed clear, timeout, late reply and retry use shared snapshots',
    (r) {
      r.snapshot([state(washer, 'on', 1), state(dryer, 'on', 1)]);
      r.hide(r.service.visible.first);
      r.clock.elapse(const Duration(minutes: 5));
      expect(r.requests, hasLength(2));
      r.snapshot([state(washer, 'off', 3)]);
      expect(r.names, isEmpty);
      r.event(washer, 'on', 4);
      expect(r.names, ['Washer']);
      r.clock.elapse(const Duration(minutes: 5, seconds: 30));
      expect(r.names, isEmpty);
      r.snapshot([state(washer, 'on', 5)]);
      r.event(washer, 'on', 6);
      expect(r.names, isEmpty);
      r.clock.elapse(const Duration(minutes: 4, seconds: 30));
      r.snapshot(null);
      expect(r.names, isEmpty);
      r.clock.elapse(const Duration(minutes: 5));
      r.snapshot([state(washer, 'on', 7)]);
      expect(r.names, ['Washer']);
    },
  );

  replay(
    'equal timestamp conflict withholds and resyncs without clearing suppression',
    (r) {
      r.snapshot([state(washer, 'on', 1), state(dryer, 'on', 1)]);
      r.hide(r.service.visible.first);
      r.event(dryer, 'off', 1);
      expect(r.names, isEmpty);
      expect(r.requests, hasLength(2));
      r.event(washer, 'off', 2);
      r.snapshot([state(washer, 'on', 2), state(dryer, 'on', 2)]);
      expect(r.names, ['Dryer']);
      expect(r.requests, hasLength(3));
      // A resync is not authoritative if it races another conflicting pair.
      r.event(washer, 'off', 3);
      r.snapshot([state(washer, 'on', 3), state(dryer, 'on', 2)]);
      expect(r.names, ['Dryer']);
      r.event(washer, 'on', 4);
      expect(r.names, ['Dryer']);
    },
  );

  replay(
    'rename and order retain hides; removal, addition and HA replacement reset them',
    (r) {
      r.snapshot([state(washer, 'on', 1), state(dryer, 'on', 1)]);
      r.hide(r.service.visible.first);
      final renamed = ActivityRule.edit(
        existing: washer,
        entityId: washer.entityId,
        label: 'Laundry',
        icon: 'activity',
      );
      r.service.configure(r.ha, 'home', [dryer, renamed]);
      r.clock.flushMicrotasks();
      expect(r.names, ['Dryer']);
      expect(r.requests, hasLength(1));
      r.service.configure(r.ha, 'home', [dryer]);
      r.service.configure(r.ha, 'home', [dryer, renamed]);
      r.event(washer, 'on', 2);
      expect(r.names, ['Dryer']);
      r.snapshot([state(washer, 'on', 2), state(dryer, 'on', 1)]);
      expect(r.names, ['Dryer', 'Laundry']);
      r.hide(r.service.visible.first);
      r.service.configure(r.ha, 'new', [dryer]);
      r.snapshot([state(dryer, 'on', 3)]);
      expect(r.names, ['Dryer']);
    },
  );
}
