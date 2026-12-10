import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/app_updater.dart';
import '../../services/local_api_server.dart';

/// Full-screen Android migration bridge shown by Hearth v2.9.0 so existing
/// Hearth Android tablets can back up their config and install YAHK
/// (`io.yahk.app`) in two taps.
class YahkMigrationScreen extends ConsumerStatefulWidget {
  final VoidCallback onDismiss;
  const YahkMigrationScreen({super.key, required this.onDismiss});

  @override
  ConsumerState<YahkMigrationScreen> createState() =>
      _YahkMigrationScreenState();
}

class _YahkMigrationScreenState extends ConsumerState<YahkMigrationScreen> {
  static const _latestReleaseUrl =
      'https://api.github.com/repos/chrisuthe/yahk/releases/latest';

  final _installer = MethodChannelAppInstaller();
  StreamSubscription<InstallResult>? _installSub;

  String? _ip;
  bool _busy = false;
  double? _progress;
  String? _status;
  String? _error;
  bool _installed = false;

  @override
  void initState() {
    super.initState();
    _loadIp();
    _installSub = _installer.results.listen((res) {
      if (!mounted) return;
      if (res.status == InstallResult.success) {
        setState(() {
          _busy = false;
          _installed = true;
          _status =
              'YAHK installed! Open YAHK from your apps to finish setup, then you can uninstall Hearth.';
          _error = null;
        });
      } else if (res.status == InstallResult.aborted) {
        setState(() {
          _busy = false;
          _status = null;
          _error = 'Installation cancelled. Tap below to try again.';
        });
      } else if (res.status != InstallResult.pendingUserAction) {
        setState(() {
          _busy = false;
          _status = null;
          _error = res.message ?? 'Install failed (code ${res.status}).';
        });
      }
    });
  }

  Future<void> _loadIp() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback && mounted) {
            setState(() => _ip = addr.address);
            return;
          }
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _installSub?.cancel();
    super.dispose();
  }

  Future<void> _installYahk() async {
    setState(() {
      _busy = true;
      _progress = null;
      _error = null;
      _status = 'Checking install permission…';
    });

    try {
      final allowed = await _installer.canInstall();
      if (!allowed) {
        setState(() {
          _busy = false;
          _status =
              'Enable "Install unknown apps" for Hearth, then tap Install YAHK again.';
        });
        await _installer.openInstallSettings();
        return;
      }

      setState(() => _status = 'Finding latest YAHK release…');
      final dio = Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(minutes: 3),
      ));
      final relResp = await dio.get<Map<String, dynamic>>(_latestReleaseUrl);
      final data = relResp.data ?? const <String, dynamic>{};
      final tag = (data['tag_name'] as String?) ?? 'latest';
      final assets = (data['assets'] as List?)?.cast<Map<String, dynamic>>() ??
          const <Map<String, dynamic>>[];

      Map<String, dynamic>? apkAsset;
      Map<String, dynamic>? shaAsset;
      for (final a in assets) {
        final name = (a['name'] as String?) ?? '';
        if (name.startsWith('yahk-android-') && name.endsWith('.apk')) {
          apkAsset = a;
        } else if (name.startsWith('yahk-android-') &&
            name.endsWith('.sha256')) {
          shaAsset = a;
        }
      }
      if (apkAsset == null) {
        throw Exception('No YAHK Android APK found on release $tag.');
      }

      final apkUrl = apkAsset['browser_download_url'] as String;
      final dir = await getTemporaryDirectory();
      final apkFile = File('${dir.path}/yahk-migration.apk');

      setState(() {
        _status = 'Downloading YAHK $tag…';
        _progress = 0;
      });
      await dio.download(
        apkUrl,
        apkFile.path,
        onReceiveProgress: (rec, total) {
          if (!mounted || total <= 0) return;
          setState(() => _progress = rec / total);
        },
      );

      if (shaAsset != null) {
        setState(() {
          _status = 'Verifying download…';
          _progress = null;
        });
        final shaUrl = shaAsset['browser_download_url'] as String;
        final shaResp = await dio.get<String>(
          shaUrl,
          options: Options(responseType: ResponseType.plain),
        );
        final expected =
            (shaResp.data ?? '').trim().split(RegExp(r'\s+')).first.toLowerCase();
        if (expected.length == 64) {
          final actual =
              (await sha256.bind(apkFile.openRead()).first).toString();
          if (actual != expected) {
            throw Exception('Download checksum mismatch — please try again.');
          }
        }
      }

      setState(() {
        _status = 'Confirm the Android install prompt to install YAHK…';
        _progress = null;
      });
      await _installer.install(apkFile.path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _progress = null;
        _status = null;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pin = ref.watch(webPinProvider);
    final url = _ip != null ? 'http://$_ip:8090' : 'http://<tablet-ip>:8090';

    return Scaffold(
      backgroundColor: const Color(0xFF09090B),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: const Color(0xFF13161F),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: const Color(0x47FBBF24),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Hearth is now YAHK',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      "Yet Another Home Kiosk — Yahkity Yahk, don't send data back.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFFFBBF24),
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Because YAHK uses a new Android app ID (io.yahk.app), '
                      'it installs as a separate app alongside Hearth. Your '
                      'settings and alarms are safe — follow these two quick steps:',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: Color(0xFFCBD5E1),
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF09090B),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '1. Save your Hearth backup (recommended)',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Open $url in a browser (PIN: $pin) → System → Download Backup. '
                            'YAHK imports Hearth backups directly.',
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF94A3B8),
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF09090B),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '2. Install YAHK',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 10),
                          ElevatedButton(
                            onPressed: _busy ? null : _installYahk,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFF59E0B),
                              foregroundColor: const Color(0xFF09090B),
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                            child: Text(
                              _installed
                                  ? 'Re-install YAHK'
                                  : (_busy
                                      ? 'Working…'
                                      : 'Download & Install YAHK'),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (_progress != null) ...[
                            const SizedBox(height: 10),
                            LinearProgressIndicator(
                              value: _progress,
                              color: const Color(0xFFFBBF24),
                              backgroundColor: Colors.white12,
                            ),
                          ],
                          if (_status != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              _status!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: _installed
                                    ? const Color(0xFF4ADE80)
                                    : const Color(0xFFFDE68A),
                              ),
                            ),
                          ],
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Color(0xFFF87171),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextButton(
                      onPressed: widget.onDismiss,
                      child: const Text(
                        'Continue to Hearth for now',
                        style: TextStyle(color: Color(0xFF94A3B8)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
