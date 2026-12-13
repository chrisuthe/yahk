import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/services/hostname_service.dart';

/// A Pi named [name]. Records helper calls instead of running sudo.
HostnameService _pi(
  List<List<String>> calls, {
  String name = 'yahk-3f9a',
  bool helperInstalled = true,
  int exitCode = 0,
  String stderr = '',
}) =>
    HostnameService(
      hostname: () => name,
      isLinux: true,
      isAndroid: false,
      fileExists: (p) => helperInstalled && p == kHostnameHelper,
      readFile: (_) => null,
      runProcess: (exe, args) async {
        calls.add([exe, ...args]);
        return ProcessResult(0, exitCode, '', stderr);
      },
    );

void main() {
  group('current', () {
    test('is the hostname', () {
      expect(_pi([]).current, 'yahk-3f9a');
    });

    test("is avahi's host-name= pin when there is one", () {
      HostnameService pinned(String conf) => HostnameService(
            hostname: () => 'hearthDev',
            isLinux: true,
            isAndroid: false,
            readFile: (p) => p == '/etc/avahi/avahi-daemon.conf' ? conf : null,
          );
      expect(
          pinned('[server]\nhost-name=hearth\ndomain-name=local\n').current,
          'hearth');
      expect(pinned('[server]\n#host-name=foo\n').current, 'hearthDev');
    });

    test('is the first label of a fully qualified name', () {
      expect(_pi([], name: 'kitchen.lan').current, 'kitchen');
    });

    test('is null for an empty name, localhost, or a failed lookup', () {
      expect(_pi([], name: '  ').current, isNull);
      expect(_pi([], name: 'LocalHost').current, isNull);
      expect(
          HostnameService(
                  hostname: () => throw const OSError('x'),
                  readFile: (_) => null)
              .current,
          isNull);
    });

    test('is null on Android, where nothing publishes it', () {
      final android = HostnameService(
          hostname: () => 'tablet', isLinux: false, isAndroid: true);
      expect(android.current, isNull);
    });
  });

  group('canRename', () {
    test('needs Linux and the helper', () {
      expect(_pi([]).canRename, isTrue);
      expect(_pi([], helperInstalled: false).canRename, isFalse);
      final windows = HostnameService(
          hostname: () => 'dev',
          isLinux: false,
          isAndroid: false,
          fileExists: (_) => true);
      expect(windows.canRename, isFalse);
    });
  });

  group('validate', () {
    test('accepts one DNS label, any case', () {
      for (final ok in ['kitchen', 'Kitchen-2', 'a', '9', 'a' * 63]) {
        expect(HostnameService.validate(ok), isNull, reason: ok);
      }
    });

    test('rejects what the helper rejects', () {
      for (final bad in [
        '',
        '   ',
        'a' * 64,
        '-kitchen',
        'kitchen-',
        '--foo',
        'kitchen.local',
        'my kitchen',
        'a;reboot',
        r'$(id)',
        'kitchen\nx',
        'kitchen_1',
        'küche',
      ]) {
        expect(HostnameService.validate(bad), isNotNull, reason: bad);
      }
    });
  });

  group('rename', () {
    test('runs the helper through sudo -n with the lowercased name', () async {
      final calls = <List<String>>[];
      expect(await _pi(calls).rename('  Kitchen '), isNull);
      expect(calls, [
        ['sudo', '-n', kHostnameHelper, 'kitchen'],
      ]);
    });

    test('never runs the helper for an invalid name', () async {
      final calls = <List<String>>[];
      expect(await _pi(calls).rename('--help'), isNotNull);
      expect(await _pi(calls).rename('a.b'), isNotNull);
      expect(calls, isEmpty);
    });

    test('never runs the helper when it is not installed', () async {
      final calls = <List<String>>[];
      expect(await _pi(calls, helperInstalled: false).rename('kitchen'),
          'Renaming is not available on this device');
      expect(calls, isEmpty);
    });

    test('reports the helper error', () async {
      final calls = <List<String>>[];
      final service =
          _pi(calls, exitCode: 1, stderr: 'sudo: a password is required\n');
      expect(await service.rename('kitchen'), 'sudo: a password is required');
    });

    test('reports a failure to start sudo', () async {
      final service = HostnameService(
        hostname: () => 'yahk-3f9a',
        isLinux: true,
        isAndroid: false,
        fileExists: (_) => true,
        runProcess: (_, _) async => throw const ProcessException('sudo', []),
      );
      expect(await service.rename('kitchen'), 'Rename failed');
    });
  });

  test('localPortalUrl', () {
    expect(localPortalUrl('yahk-3f9a'), 'http://yahk-3f9a.local:8090');
    expect(localPortalUrl(null), isNull);
  });
}
