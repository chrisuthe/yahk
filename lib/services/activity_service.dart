import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../config/activity_rule.dart';
import '../config/hub_config.dart';
import '../utils/logger.dart';
import 'home_assistant_service.dart';

class RunningActivity {
  final ActivityRule rule;
  final int generation;
  const RunningActivity(this.rule, this.generation);
}

class ActivityStore {
  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/activity_cycles.json');
  }

  Future<String?> read() async {
    final file = await _file();
    return await file.exists() ? file.readAsString() : null;
  }

  Future<void> write(String data) async {
    final file = await _file();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(data, flush: true);
    await temp.rename(file.path);
  }
}

typedef _Cycle = ({int generation, bool hidden});
typedef _Report = ({DateTime? time, String? state});

_Report _report(String id, Map? data, [String? fired]) {
  final timestamp = data?['last_updated'];
  final updated = timestamp is String && timestamp.contains('T')
      ? DateTime.tryParse(timestamp)
      : null;
  final state = data?['state'];
  return (
    time: updated ?? DateTime.tryParse(fired ?? ''),
    state: updated != null && data?['entity_id'] == id && state is String
        ? state
        : null,
  );
}

class _Sensor {
  final List<_Report> pending = [];
  _Report? latest;
  _Cycle? beforeLatest;
  bool confirmed = false;
  bool conflict = false;
}

/// One writer for the lifetime of the app. Socket callbacks, configuration
/// changes and taps all queue behind restore and any outstanding disk write.
class ActivityService extends ChangeNotifier {
  final ActivityStore _store;
  late Future<void> _tail;
  StreamSubscription<HaStateFrame>? _subscription;
  HomeAssistantService? _ha;
  Timer? _poll;
  bool _disposed = false;
  bool _fetching = false;
  bool _ready = false;
  int _session = 0;
  int _generation = 0;
  String _saved = '{}';
  List<ActivityRule> _rules = const [];
  Set<String> _configured = {};
  final _sensors = <String, _Sensor>{};
  Map<String, String> _keys = const {};
  Map<String, String> _byEntity = const {};
  final _cycles = <String, _Cycle>{};
  List<RunningActivity> _visible = const [];
  List<RunningActivity> get visible => _visible;

  ActivityService([ActivityStore? store]) : _store = store ?? ActivityStore() {
    _tail = _restore();
  }

  Future<void> _restore() async {
    try {
      final raw = await _store.read();
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in map.entries) {
        final value = entry.value;
        if (value case {'generation': int generation, 'hidden': bool hidden}) {
          _cycles[entry.key] = (generation: generation, hidden: hidden);
          if (generation > _generation) _generation = generation;
        }
      }
      _saved = raw;
    } catch (e) {
      Log.e('Activities', 'Could not restore cycles: $e');
    }
  }

  Future<bool> _save() async {
    final data = jsonEncode({
      for (final e in _cycles.entries)
        e.key: {'generation': e.value.generation, 'hidden': e.value.hidden},
    });
    if (data == _saved) return true;
    try {
      await _store.write(data);
      _saved = data;
      return true;
    } catch (e) {
      Log.e('Activities', 'Could not save cycles: $e');
      return false;
    }
  }

  void configure(
    HomeAssistantService? ha,
    String url,
    List<ActivityRule> rules,
  ) {
    final changed = ha != _ha;
    // Namespace the stored local id without writing HA configuration to disk.
    final keys = {
      for (final r in rules)
        r.id: sha256
            .convert(utf8.encode(jsonEncode([url, r.id, r.entityId])))
            .toString(),
    };
    final current = keys.values.toSet();
    final added = !_configured.containsAll(current);
    _configured = current;
    if (changed) {
      _subscription?.cancel();
      _poll?.cancel();
      _ha = ha;
    }
    final session = ha?.connectionGeneration ?? 0;
    _tail = _tail.then((_) async {
      _rules = rules;
      _keys = keys;
      _byEntity = {for (final r in rules) r.entityId: keys[r.id]!};
      _cycles.removeWhere((key, _) => !current.contains(key));
      _sensors.removeWhere((key, _) => !current.contains(key));
      if (changed) {
        _session = session;
        _withdraw();
      }
      for (final key in current) {
        _sensors.putIfAbsent(key, _Sensor.new);
      }
      if (changed || added) _fetching = true;
      _publish();
      await _save();
    });
    if (changed && ha != null) {
      _subscription = ha.stateFrames.listen((frame) {
        _tail = _tail.then((_) => _receive(frame));
      });
      _poll = Timer.periodic(
        const Duration(minutes: 5),
        (_) => ha.refreshStates(),
      );
    }
    if (changed || added) ha?.refreshStates();
  }

  void _withdraw() {
    _ready = _fetching = false;
    for (final sensor in _sensors.values) {
      sensor.confirmed = false;
      sensor.pending.clear();
    }
  }

  Future<void> _receive(HaStateFrame frame) async {
    if (frame.session < _session || _disposed) return;
    if (frame.session != _session) {
      _withdraw();
      _session = frame.session;
    }
    switch (frame) {
      case HaSnapshotStarted():
        _fetching = true;
        return;
      case HaStateChange():
        final key = _byEntity[frame.entityId];
        if (key == null) return;
        final sensor = _sensors[key]!;
        sensor.pending.add(_report(frame.entityId, frame.state, frame.fired));
        if (_fetching) return;
        _apply(key, sensor);
      case HaSnapshot() || HaDisconnected():
        final states = frame is HaSnapshot ? frame.states : null;
        _fetching = false;
        _ready = states != null;
        final present = <String>{};
        if (states != null) {
          for (final state in states.whereType<Map>()) {
            final id = state['entity_id'];
            if (id is! String) continue;
            final key = _byEntity[id];
            if (key == null) continue;
            present.add(key);
            _sensors[key]!.pending.add(_report(id, state));
          }
        }
        for (final entry in _sensors.entries) {
          _apply(entry.key, entry.value, snapshot: _ready);
          if (!present.contains(entry.key)) entry.value.confirmed = false;
        }
    }
    _publish();
    await _save();
  }

  void _apply(String key, _Sensor sensor, {bool snapshot = false}) {
    final reports = sensor.pending;
    final malformed = reports.any((r) => r.time == null);
    reports.removeWhere((r) => r.time == null);
    reports.sort((a, b) => a.time!.compareTo(b.time!));
    final resync = snapshot && sensor.conflict;
    var resolving = resync;
    for (final report in reports) {
      final previous = sensor.latest;
      if (previous != null) {
        final order = report.time!.compareTo(previous.time!);
        if (order < 0) continue;
        if (order == 0 && !resolving) {
          if (report.state != previous.state) {
            // Undo a tentative clear at this timestamp. Never let an
            // ambiguous off rearm a hidden load.
            if (sensor.beforeLatest != null && !_cycles.containsKey(key)) {
              _cycles[key] = sensor.beforeLatest!;
            }
            resolving = false;
            sensor.conflict = true;
          }
          sensor.confirmed = !sensor.conflict && report.state == 'on';
          continue;
        }
      }
      sensor.conflict = false;
      sensor.latest = report;
      sensor.beforeLatest = _cycles[key];
      sensor.confirmed = report.state == 'on';
      if (report.state == 'off') {
        _cycles.remove(key);
      } else if (sensor.confirmed) {
        _cycles.putIfAbsent(
          key,
          () => (generation: ++_generation, hidden: false),
        );
      }
    }
    reports.clear();
    if (malformed) sensor.confirmed = false;
    if (sensor.conflict && !resync) _ha?.refreshStates();
  }

  /// A stale tap is a no-op. Only an actual failed save needs user feedback.
  Future<bool> hide(RunningActivity item) {
    final result = _tail.then((_) async {
      final key = _keys[item.rule.id];
      final cycle = _cycles[key];
      if (key == null ||
          cycle == null ||
          cycle.generation != item.generation ||
          cycle.hidden ||
          !_ready ||
          !_sensors[key]!.confirmed) {
        return true;
      }
      _cycles[key] = (generation: cycle.generation, hidden: true);
      if (!await _save()) {
        _cycles[key] = cycle;
        return false;
      }
      _publish();
      return true;
    });
    _tail = result.then((_) {});
    return result;
  }

  void _publish() {
    if (_disposed) return;
    final next = <RunningActivity>[];
    if (_ready) {
      for (final rule in _rules) {
        final key = _keys[rule.id]!;
        final cycle = _cycles[key];
        if (cycle != null && !cycle.hidden && _sensors[key]!.confirmed) {
          next.add(RunningActivity(rule, cycle.generation));
        }
      }
    }
    if (next.length == _visible.length &&
        next.indexed.every(
          (e) =>
              e.$2.rule == _visible[e.$1].rule &&
              e.$2.generation == _visible[e.$1].generation,
        )) {
      return;
    }
    _visible = List.unmodifiable(next);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _poll?.cancel();
    super.dispose();
  }
}

final _source = Provider((ref) {
  final (rules, url) = ref.watch(
    hubConfigProvider.select((c) => (c.activityRules, c.haUrl)),
  );
  return (
    rules.isEmpty ? null : ref.watch(homeAssistantServiceProvider),
    url,
    rules,
  );
});

final activityServiceProvider = ChangeNotifierProvider<ActivityService>((ref) {
  final service = ActivityService();
  ref.listen(
    _source,
    (_, source) => service.configure(source.$1, source.$2, source.$3),
    fireImmediately: true,
  );
  return service;
});
