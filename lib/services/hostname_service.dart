import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/logger.dart';
import 'display_rotation_service.dart' show ProcessRunner;

/// Root-owned helper `setup-pi.sh` and the OTA updater install
/// (`scripts/yahk-set-hostname.sh`). `/etc/sudoers.d/yahk-hostname` lets the
/// yahk user run it.
const kHostnameHelper = '/usr/local/bin/yahk-set-hostname';

/// One DNS label, lowercase: the same rule the helper enforces. The helper is
/// the security boundary; this only gives the UI an early answer.
final _label = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// `http://<hostname>.local:8090`, or null when there is no real hostname.
String? localPortalUrl(String? hostname) =>
    hostname == null ? null : 'http://$hostname.local:8090';

const _avahiConf = '/etc/avahi/avahi-daemon.conf';

/// An uncommented `host-name=` line in avahi's config.
final _avahiPin = RegExp(r'^\s*host-name\s*=\s*(\S+)\s*$', multiLine: true);

/// Reads the device's hostname and, on a Pi with the helper installed,
/// renames it. Platform, file check and process runner are injected so this
/// is testable off-device.
class HostnameService {
  static const _tag = 'Hostname';

  final String Function() _hostname;
  final bool _isLinux;
  final bool _isAndroid;
  final bool Function(String path) _fileExists;
  final String? Function(String path) _readFile;
  final ProcessRunner _run;

  HostnameService({
    String Function()? hostname,
    bool? isLinux,
    bool? isAndroid,
    bool Function(String path)? fileExists,
    String? Function(String path)? readFile,
    ProcessRunner? runProcess,
  })  : _hostname = hostname ?? (() => Platform.localHostname),
        _isLinux = isLinux ?? (!kIsWeb && Platform.isLinux),
        _isAndroid = isAndroid ?? (!kIsWeb && Platform.isAndroid),
        _fileExists = fileExists ?? ((p) => File(p).existsSync()),
        _readFile = readFile ?? _readOrNull,
        _run = runProcess ?? Process.run;

  static String? _readOrNull(String path) {
    try {
      return File(path).readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  /// The name this device answers to as `<name>.local`, or null where there
  /// is none: Android (nothing publishes it), or an empty / `localhost`
  /// lookup. Only the first label of a fully qualified name, as avahi
  /// publishes it. On Linux a `host-name=` pin in avahi's config wins: Pis
  /// set up before per-device names published a fixed name that way, and on
  /// images where cloud-init restores the flashed hostname at boot the pin
  /// and the hostname differ.
  String? get current {
    if (_isAndroid) return null;
    if (_isLinux) {
      final pinned =
          _avahiPin.firstMatch(_readFile(_avahiConf) ?? '')?.group(1);
      if (pinned != null) return pinned;
    }
    try {
      final h = _hostname().trim().split('.').first;
      if (h.isEmpty || h.toLowerCase() == 'localhost') return null;
      return h;
    } catch (_) {
      return null;
    }
  }

  /// True on Linux, where a missing helper is worth explaining.
  bool get isLinux => _isLinux;

  /// Linux with the helper installed. The sudoers rule is installed with it.
  bool get canRename => _isLinux && _fileExists(kHostnameHelper);

  /// The form the helper will apply: trimmed and lowercased.
  static String normalize(String name) => name.trim().toLowerCase();

  /// Null when [name] is acceptable, otherwise why not.
  static String? validate(String name) {
    final n = normalize(name);
    if (n.isEmpty) return 'Enter a name';
    if (n.length > 63) return 'Use at most 63 characters';
    if (!_label.hasMatch(n)) {
      return 'Use letters, digits and hyphens, not starting or ending '
          'with a hyphen';
    }
    return null;
  }

  /// Renames the device. Returns null on success, otherwise the reason it
  /// did not happen. An invalid name never reaches the helper.
  Future<String?> rename(String name) async {
    final error = validate(name);
    if (error != null) return error;
    if (!canRename) return 'Renaming is not available on this device';
    try {
      // -n: fail fast when the sudoers rule is missing instead of waiting on
      // a password prompt nobody can answer.
      final result =
          await _run('sudo', ['-n', kHostnameHelper, normalize(name)]);
      if (result.exitCode == 0) {
        Log.i(_tag, 'Renamed to ${normalize(name)}');
        return null;
      }
      final stderr = '${result.stderr}'.trim();
      Log.w(_tag, 'rename failed (exit ${result.exitCode}): $stderr');
      return stderr.isEmpty ? 'Rename failed' : stderr;
    } catch (e) {
      Log.w(_tag, 'rename failed: $e');
      return 'Rename failed';
    }
  }
}

final hostnameServiceProvider =
    Provider<HostnameService>((ref) => HostnameService());

/// The current hostname. Invalidate it after a rename so the URLs that show
/// it follow. Auto-disposed, so a rename from the portal shows the next time
/// a screen that reads it opens.
final hostnameProvider = Provider.autoDispose<String?>(
    (ref) => ref.watch(hostnameServiceProvider).current);
