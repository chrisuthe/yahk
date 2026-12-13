@TestOn('linux || mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/display_orientation.dart';

/// Drives the Pi shell scripts with stubbed system commands. They are the only
/// thing standing between a config value and the kiosk booting, so the
/// fallbacks get the same coverage as the Dart side.
void main() {
  late Directory tmp;
  late String stubBin;

  void writeStub(String name, String body) {
    final f = File('$stubBin/$name')..writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('chmod', ['+x', f.path]);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yahk_scripts_');
    stubBin = '${tmp.path}/bin';
    Directory(stubBin).createSync();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('yahk-launch.sh', () {
    String launch({String? config, bool configExists = true}) {
      writeStub('flutter-pi', r'echo "$* applied=$YAHK_APPLIED_ROTATION"');
      final configFile = File('${tmp.path}/hub_config.json');
      if (config != null) configFile.writeAsStringSync(config);
      final result = Process.runSync('sh', [
        'scripts/yahk-launch.sh'
      ], environment: {
        'YAHK_FLUTTER_PI': '$stubBin/flutter-pi',
        'YAHK_CONFIG_FILE': configExists ? configFile.path : '',
      });
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return (result.stdout as String).trim();
    }

    String expected(int degrees) => '--release --rotation $degrees '
        '--mirror-connector HDMI-A-2 /opt/yahk/bundle applied=$degrees';

    test('passes the same rotation DisplayOrientation maps to', () {
      for (final o in DisplayOrientation.values) {
        final out = launch(
            config: '{"uiScale":1.0,"displayOrientation":"${o.wire}","x":"y"}');
        expect(out, expected(o.piRotationDegrees), reason: o.wire);
      }
    });

    test('falls back to 0 for a missing key, garbage value or broken file',
        () {
      expect(launch(config: '{"uiScale":1.0}'), expected(0));
      expect(launch(config: '{"displayOrientation":"sideways"}'), expected(0));
      expect(launch(config: '{"displayOrientation":90}'), expected(0));
      expect(launch(config: 'not json'), expected(0));
      expect(launch(config: ''), expected(0));
    });

    test('falls back to 0 when there is no config file', () {
      expect(launch(), expected(0));
      expect(launch(configExists: false), expected(0));
    });
  });

  group('yahk-updater.sh --migrate-only', () {
    late String root;
    late String bundle;
    late File calls;

    const legacyUnit = '[Service]\n'
        'ExecStart=/usr/local/bin/flutter-pi --release --mirror-connector '
        'HDMI-A-2 /opt/yahk/bundle\n';

    ProcessResult migrate() => Process.runSync('sh', [
          'scripts/yahk-updater.sh',
          '--migrate-only'
        ], environment: {
          'PATH': '$stubBin:${Platform.environment['PATH']}',
          'YAHK_SYSROOT': root,
          'YAHK_BUNDLE_DIR': bundle,
        });

    /// Every file under the fake root with its content and mode.
    Map<String, String> snapshot() => {
          for (final f in Directory(root)
              .listSync(recursive: true)
              .whereType<File>())
            f.path:
                '${f.statSync().modeString()} ${f.statSync().modified} ${f.readAsStringSync()}',
        };

    setUp(() {
      root = '${tmp.path}/root';
      bundle = '${tmp.path}/bundle';
      calls = File('${tmp.path}/calls');
      Directory('$root/etc/systemd/system').createSync(recursive: true);
      Directory('$root/etc/sudoers.d').createSync(recursive: true);
      Directory(bundle).createSync();
      File('$root/etc/systemd/system/yahk.service')
          .writeAsStringSync(legacyUnit);
      File('scripts/yahk-launch.sh').copySync('$bundle/yahk-launch.sh');
      File('scripts/yahk-set-hostname.sh')
          .copySync('$bundle/yahk-set-hostname.sh');
      writeStub('logger', 'exit 0');
      // The updater must never rename the device.
      writeStub('hostnamectl', 'echo "hostnamectl \$*" >> ${calls.path}');
      writeStub('systemctl', 'echo "systemctl \$*" >> ${calls.path}');
      writeStub('visudo', 'exit 0');
    });

    test('installs the launcher, drop-in and sudoers rule', () {
      final result = migrate();
      expect(result.exitCode, 0, reason: '${result.stderr}');

      final launcher = File('$root/usr/local/bin/yahk-launch');
      expect(launcher.readAsStringSync(),
          File('scripts/yahk-launch.sh').readAsStringSync());
      expect(launcher.statSync().modeString(), 'rwxr-xr-x');

      expect(
        File('$root/etc/systemd/system/yahk.service.d/10-launcher.conf')
            .readAsStringSync(),
        '[Service]\nExecStart=\nExecStart=/usr/local/bin/yahk-launch\n',
      );
      // The unit itself is left alone — removing the drop-in undoes the move.
      expect(
          File('$root/etc/systemd/system/yahk.service').readAsStringSync(),
          legacyUnit);

      final sudoers = File('$root/etc/sudoers.d/yahk-restart');
      expect(sudoers.readAsStringSync(),
          'yahk ALL=(root) NOPASSWD: /usr/bin/systemctl restart yahk.service\n');
      expect(sudoers.statSync().modeString(), 'r--r-----');
      expect(calls.readAsStringSync(), 'systemctl daemon-reload\n');
    });

    test('installs the hostname helper and only its sudoers rule', () {
      final result = migrate();
      expect(result.exitCode, 0, reason: '${result.stderr}');

      final helper = File('$root/usr/local/bin/yahk-set-hostname');
      expect(helper.readAsStringSync(),
          File('scripts/yahk-set-hostname.sh').readAsStringSync());
      expect(helper.statSync().modeString(), 'rwxr-xr-x');

      final sudoers = File('$root/etc/sudoers.d/yahk-hostname');
      expect(sudoers.readAsStringSync(),
          'yahk ALL=(root) NOPASSWD: /usr/local/bin/yahk-set-hostname\n');
      expect(sudoers.statSync().modeString(), 'r--r-----');
      // Installing it renames nothing.
      expect(calls.readAsStringSync(), isNot(contains('hostnamectl')));
      expect(calls.readAsStringSync(), isNot(contains('avahi')));
    });

    test('adds no hostname rule when the bundle has no helper', () {
      File('$bundle/yahk-set-hostname.sh').deleteSync();
      expect(migrate().exitCode, isNot(0));
      expect(File('$root/usr/local/bin/yahk-set-hostname').existsSync(),
          isFalse);
      expect(File('$root/etc/sudoers.d/yahk-hostname').existsSync(), isFalse);
      // The launcher migration does not depend on it.
      expect(File('$root/etc/sudoers.d/yahk-restart').existsSync(), isTrue);
    });

    test('a second run changes nothing', () {
      expect(migrate().exitCode, 0);
      final before = snapshot();
      calls.writeAsStringSync('');

      expect(migrate().exitCode, 0);
      expect(snapshot(), before);
      expect(calls.readAsStringSync(), isEmpty);
    });

    test('adds no drop-in when the unit already execs the launcher', () {
      File('$root/etc/systemd/system/yahk.service').writeAsStringSync(
          '[Service]\nExecStart=/usr/local/bin/yahk-launch\n');
      expect(migrate().exitCode, 0);
      expect(Directory('$root/etc/systemd/system/yahk.service.d').existsSync(),
          isFalse);
      expect(calls.existsSync(), isFalse);
    });

    test('leaves the unit alone when the bundle has no launcher', () {
      File('$bundle/yahk-launch.sh').deleteSync();
      expect(migrate().exitCode, isNot(0));
      expect(Directory('$root/etc/systemd/system/yahk.service.d').existsSync(),
          isFalse);
      expect(File('$root/etc/sudoers.d/yahk-restart').existsSync(), isFalse);
    });

    test('does not install a sudoers rule visudo rejects', () {
      writeStub('visudo', 'exit 1');
      expect(migrate().exitCode, isNot(0));
      expect(Directory('$root/etc/sudoers.d').listSync(), isEmpty);
    });
  });

  group('yahk-set-hostname.sh', () {
    late String root;
    late File calls;
    late File name;

    const stockHosts = '127.0.0.1\tlocalhost\n'
        '::1\t\tlocalhost ip6-localhost ip6-loopback\n'
        '\n'
        '127.0.1.1\t\traspberrypi\n';
    const avahiConf = '[server]\nhost-name=yahk\ndomain-name=local\n';

    File hosts() => File('$root/etc/hosts');
    File avahi() => File('$root/etc/avahi/avahi-daemon.conf');

    ProcessResult run(List<String> args) => Process.runSync(
            'sh', ['scripts/yahk-set-hostname.sh', ...args],
            environment: {
              'PATH': '$stubBin:${Platform.environment['PATH']}',
              'YAHK_SYSROOT': root,
            });

    /// Every file under the fake root with its content and mode.
    Map<String, String> snapshot() => {
          for (final f in Directory(root)
              .listSync(recursive: true)
              .whereType<File>())
            f.path:
                '${f.statSync().modeString()} ${f.statSync().modified} ${f.readAsStringSync()}',
        };

    setUp(() {
      root = '${tmp.path}/root';
      calls = File('${tmp.path}/calls');
      name = File('${tmp.path}/name')..writeAsStringSync('raspberrypi\n');
      Directory('$root/etc/avahi').createSync(recursive: true);
      Directory('$root/sys/firmware/devicetree/base')
          .createSync(recursive: true);
      hosts().writeAsStringSync(stockHosts);
      avahi().writeAsStringSync(avahiConf);
      File('$root/sys/firmware/devicetree/base/serial-number')
          .writeAsStringSync('d83add36ab12cd9f\x00');
      writeStub('hostname', 'cat ${name.path}');
      writeStub('hostnamectl',
          'echo "hostnamectl \$*" >> ${calls.path}; echo "\$2" > ${name.path}');
      writeStub('systemctl', 'echo "systemctl \$*" >> ${calls.path}');
    });

    String callLog() => calls.existsSync() ? calls.readAsStringSync() : '';

    test('sets a valid name, lowercased, and republishes it', () {
      final result = run(['Kitchen-2']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(callLog(),
          'hostnamectl set-hostname kitchen-2\n'
          'systemctl try-restart avahi-daemon.service\n');
      expect(
          hosts().readAsStringSync(),
          '127.0.0.1\tlocalhost\n'
          '::1\t\tlocalhost ip6-localhost ip6-loopback\n'
          '\n'
          '127.0.1.1\tkitchen-2\n');
      expect(hosts().statSync().modeString(), 'rw-r--r--');
    });

    test('rejects invalid names and changes nothing', () {
      final before = snapshot();
      for (final bad in [
        '',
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
      ]) {
        final result = run([bad]);
        expect(result.exitCode, isNot(0), reason: bad);
        expect(result.stderr, contains('invalid hostname'), reason: bad);
      }
      expect(run([]).exitCode, isNot(0));
      expect(run(['a', 'b']).exitCode, isNot(0));
      expect(snapshot(), before);
      expect(callLog(), isEmpty);
    });

    test('accepts a 63-character name', () {
      expect(run(['a' * 63]).exitCode, 0);
    });

    test('leaves exactly one 127.0.1.1 line and drops the legacy ones', () {
      hosts().writeAsStringSync('127.0.0.1\tlocalhost\n'
          '127.0.1.1\traspberrypi\n'
          '127.0.0.1 hearth\n'
          '127.0.1.1 stale\n'
          '127.0.0.1 yahk\n');
      expect(run(['kitchen']).exitCode, 0);
      expect(hosts().readAsStringSync(),
          '127.0.0.1\tlocalhost\n127.0.1.1\tkitchen\n');
    });

    test('adds a 127.0.1.1 line when there is none', () {
      hosts().writeAsStringSync('127.0.0.1\tlocalhost\n');
      expect(run(['kitchen']).exitCode, 0);
      expect(hosts().readAsStringSync(),
          '127.0.0.1\tlocalhost\n127.0.1.1\tkitchen\n');
    });

    test('unpins avahi from host-name=yahk', () {
      expect(run(['kitchen']).exitCode, 0);
      expect(avahi().readAsStringSync(), '[server]\ndomain-name=local\n');
    });

    test('stops cloud-init putting back the flashed hostname', () {
      // Raspberry Pi Imager images: cloud-init re-applies the flashed name
      // and re-renders /etc/hosts from this template on every boot.
      Directory('$root/etc/cloud/cloud.cfg.d').createSync(recursive: true);
      Directory('$root/etc/cloud/templates').createSync(recursive: true);
      final template = File('$root/etc/cloud/templates/hosts.debian.tmpl')
        ..writeAsStringSync('## template:jinja\n'
            '127.0.1.1 {{fqdn}} {{hostname}}\n'
            '127.0.0.1 localhost\n');

      expect(run(['kitchen']).exitCode, 0);
      expect(
          File('$root/etc/cloud/cloud.cfg.d/99-yahk-hostname.cfg')
              .readAsStringSync(),
          contains('\npreserve_hostname: true\n'));
      expect(template.readAsStringSync(),
          '## template:jinja\n127.0.1.1\tkitchen\n127.0.0.1 localhost\n');

      final before = snapshot();
      expect(run(['kitchen']).exitCode, 0);
      expect(snapshot(), before);
    });

    test('leaves cloud-init alone where it is not installed', () {
      expect(run(['kitchen']).exitCode, 0);
      expect(Directory('$root/etc/cloud').existsSync(), isFalse);
    });

    test('setting the current name again changes nothing', () {
      expect(run(['kitchen']).exitCode, 0);
      final before = snapshot();
      calls.deleteSync();
      expect(run(['kitchen']).exitCode, 0);
      expect(snapshot(), before);
      expect(callLog(), isEmpty);
    });

    group('--default', () {
      test('names a stock-named Pi from its serial', () {
        for (final stock in ['raspberrypi', 'localhost', 'yahk', 'hearth', '']) {
          name.writeAsStringSync('$stock\n');
          hosts().writeAsStringSync(stockHosts);
          final result = run(['--default']);
          expect(result.exitCode, 0, reason: '$stock: ${result.stderr}');
          expect(name.readAsStringSync().trim(), 'yahk-cd9f', reason: stock);
          expect(hosts().readAsStringSync(), contains('127.0.1.1\tyahk-cd9f\n'),
              reason: stock);
        }
      });

      test('is stable across re-runs', () {
        name.writeAsStringSync('yahk\n');
        expect(run(['--default']).exitCode, 0);
        final before = snapshot();
        calls.deleteSync();
        final again = run(['--default']);
        expect(again.exitCode, 0);
        expect(again.stdout, contains('Keeping hostname yahk-cd9f'));
        expect(snapshot(), before);
        expect(callLog(), isEmpty);
      });

      test('keeps any other name', () {
        name.writeAsStringSync('kitchen\n');
        final before = snapshot();
        expect(run(['--default']).exitCode, 0);
        expect(name.readAsStringSync().trim(), 'kitchen');
        expect(snapshot(), before);
        expect(callLog(), isEmpty);
      });

      test('falls back to the cpuinfo serial, then a MAC address', () {
        File('$root/sys/firmware/devicetree/base/serial-number').deleteSync();
        Directory('$root/proc').createSync();
        File('$root/proc/cpuinfo')
            .writeAsStringSync('Hardware\t: BCM2835\nSerial\t\t: 10000000beef1234\n');
        expect(run(['--default']).exitCode, 0);
        expect(name.readAsStringSync().trim(), 'yahk-1234');

        name.writeAsStringSync('raspberrypi\n');
        File('$root/proc/cpuinfo').deleteSync();
        Directory('$root/sys/class/net/lo').createSync(recursive: true);
        Directory('$root/sys/class/net/eth0').createSync(recursive: true);
        File('$root/sys/class/net/lo/address')
            .writeAsStringSync('00:00:00:00:00:00\n');
        File('$root/sys/class/net/eth0/address')
            .writeAsStringSync('2c:cf:67:0a:BC:De\n');
        expect(run(['--default']).exitCode, 0);
        expect(name.readAsStringSync().trim(), 'yahk-bcde');
      });
    });
  });
}
