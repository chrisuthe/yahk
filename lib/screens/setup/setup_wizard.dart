import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../app/app.dart' show kDialogBackground;
import '../../config/hub_config.dart';
import '../../services/android_kiosk_setup.dart';
import '../../services/hostname_service.dart';
import '../../services/local_api_server.dart';
import '../../services/wifi_service.dart';
import '../../app/tokens/tokens.dart';

/// First-boot setup wizard — WiFi connection only.
///
/// After connecting to WiFi (or skipping), marks setup complete and
/// transitions to the main app. Service configuration (HA, Immich, etc.)
/// is done via the web portal, at the kiosk's IP or `<hostname>.local`, port
/// 8090.
///
/// Where the OS owns Wi-Fi ([wifiManagedBySystem]) the Wi-Fi step is
/// skipped: the device is already on the network, so the wizard shows only
/// the portal address.
class SetupWizard extends ConsumerStatefulWidget {
  const SetupWizard({super.key});

  @override
  ConsumerState<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends ConsumerState<SetupWizard>
    with WidgetsBindingObserver {
  List<WifiNetwork> _networks = [];
  bool _scanning = false;
  String? _connectedSsid;
  String? _error;
  String? _ipAddress;
  AndroidKioskSetupStatus? _kioskStatus;
  int _androidStep = 0; // 0 = Kiosk Checklist, 1 = Web Portal QR

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (wifiManagedBySystem) {
      _resolveIp();
      _refreshKioskStatus();
    } else {
      _scan();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && wifiManagedBySystem) {
      _refreshKioskStatus();
    }
  }

  Future<void> _refreshKioskStatus() async {
    final setup = ref.read(androidKioskSetupProvider);
    if (!setup.supported) return;
    final status = await setup.getStatus();
    if (mounted && status != null) {
      setState(() {
        _kioskStatus = status;
      });
    }
  }

  Future<void> _openKioskSetting(String key) async {
    final setup = ref.read(androidKioskSetupProvider);
    await setup.openSetting(key);
    await _refreshKioskStatus();
  }

  Future<void> _resolveIp() async {
    try {
      final interfaces = await NetworkInterface.list();
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (addr.type == InternetAddressType.IPv4 && !addr.isLoopback) {
            if (mounted) setState(() => _ipAddress = addr.address);
            return;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    final wifi = ref.read(wifiServiceProvider);
    final networks = await wifi.scan();
    final connected = await wifi.activeConnection();
    if (mounted) {
      setState(() {
        _networks = networks;
        _connectedSsid = connected;
        _scanning = false;
      });
      if (connected != null) _resolveIp();
    }
  }

  Future<void> _connect(WifiNetwork network) async {
    if (network.isOpen) {
      final wifi = ref.read(wifiServiceProvider);
      final success = await wifi.connectOpen(network.ssid);
      if (mounted) {
        if (success) {
          setState(() => _connectedSsid = network.ssid);
          _resolveIp();
        } else {
          setState(() => _error = 'Failed to connect to ${network.ssid}');
        }
      }
      return;
    }
    final password = await _showPasswordDialog(network.ssid);
    if (password == null) return;
    setState(() => _error = null);
    final wifi = ref.read(wifiServiceProvider);
    final success = await wifi.connect(network.ssid, password);
    if (mounted) {
      if (success) {
        setState(() => _connectedSsid = network.ssid);
        _resolveIp();
      } else {
        setState(() => _error = 'Wrong password or connection failed');
      }
    }
  }

  Future<String?> _showPasswordDialog(String ssid) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kDialogBackground,
        title: Text('Enter password for $ssid'),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'WiFi password'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Connect'),
          ),
        ],
      ),
    );
  }

  Future<void> _finishSetup() async {
    // Mark setup complete so the wizard doesn't show again.
    await ref.read(hubConfigProvider.notifier).update(
          (c) => c.copyWith(setupComplete: true),
        );
  }

  @override
  Widget build(BuildContext context) {
    if (wifiManagedBySystem) return _buildWithoutWifi();
    // Material, not a coloured Container, so the network tiles' ink is not
    // painted underneath the background.
    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: YahkSpacing.x12),
              const Text(
                'Welcome to YAHK',
                style: TextStyle(fontSize: YahkFont.display, fontWeight: FontWeight.w300),
              ),
              const SizedBox(height: YahkSpacing.x2),
              Text(
                _connectedSsid != null
                    ? 'Connected to $_connectedSsid'
                    : 'Connect to WiFi to get started',
                style: TextStyle(
                  fontSize: YahkFont.bodyLg,
                  color: Colors.white.withValues(alpha: 0.5),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: YahkSpacing.x2),
                Text(_error!,
                    style: const TextStyle(color: Colors.redAccent)),
              ],
              const SizedBox(height: YahkSpacing.x6),
              if (_scanning)
                const Center(child: CircularProgressIndicator())
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: _networks.length,
                    itemBuilder: (ctx, i) {
                      final network = _networks[i];
                      final isConnected = network.ssid == _connectedSsid;
                      return ListTile(
                        leading: Icon(
                          _signalIcon(network.signalStrength),
                          color: isConnected
                              ? const Color(0xFF646CFF)
                              : Colors.white54,
                        ),
                        title: Text(network.ssid),
                        subtitle: Text(
                          network.isOpen ? 'Open' : network.security,
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.5)),
                        ),
                        trailing: isConnected
                            ? const Icon(Icons.check_circle,
                                color: Color(0xFF646CFF))
                            : network.isSecured
                                ? const Icon(Icons.lock,
                                    color: Colors.white24, size: YahkIcon.xs)
                                : null,
                        onTap:
                            isConnected ? null : () => _connect(network),
                      );
                    },
                  ),
                ),
              const SizedBox(height: YahkSpacing.x4),
              if (_connectedSsid != null) ...[
                _portalAddress(),
                const SizedBox(height: YahkSpacing.x4),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _finishSetup,
                    child: const Text('Skip'),
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: _scanning ? null : _scan,
                        child: const Text('Rescan'),
                      ),
                      const SizedBox(width: YahkSpacing.x3),
                      if (_connectedSsid != null)
                        FilledButton(
                          onPressed: _finishSetup,
                          child: const Text('Continue'),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x6),
            ],
          ),
        ),
      ),
    );
  }

  /// The IP URL when there is one, else `<hostname>.local`, else null (no
  /// address to show yet).
  String? get _portalUrl => _ipAddress != null
      ? 'http://$_ipAddress:8090'
      : localPortalUrl(ref.watch(hostnameProvider));

  Widget _buildWithoutWifi() {
    final pin = ref.watch(webPinProvider);
    final portalUrl = _portalUrl;
    final spacedPin = pin.split('').join(' ');
    final spacious = MediaQuery.sizeOf(context).height >= 760;
    final hasKioskChecklist = ref.read(androidKioskSetupProvider).supported;
    final showChecklist = hasKioskChecklist && _androidStep == 0;

    final yakHeight = spacious ? 140.0 : 88.0;
    final yakTopOffset = spacious ? -119.0 : -75.0;
    final topPad = spacious ? 124.0 : 76.0;
    final maxCardWidth = showChecklist ? 580.0 : (spacious ? 520.0 : 440.0);
    final qrSize = spacious ? 196.0 : 116.0;

    return Material(
      color: const Color(0xFF09090B),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              YahkSpacing.x6,
              topPad,
              YahkSpacing.x6,
              spacious ? YahkSpacing.x4 : YahkSpacing.x3,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxCardWidth),
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  Container(
                    width: double.infinity,
                    padding: spacious
                        ? const EdgeInsets.fromLTRB(32, 30, 32, 24)
                        : const EdgeInsets.fromLTRB(24, 22, 24, 18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF13161F),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: const Color(0x4DFBBF24),
                        width: 1.5,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x33F59E0B),
                          blurRadius: 56,
                          spreadRadius: -16,
                          offset: Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Welcome to YAHK',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: spacious ? 34 : 28,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFF8FAFC),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "Yahkity Yahk, don't send data back.",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: spacious ? 15 : 13,
                            fontStyle: FontStyle.italic,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFFFBBF24),
                          ),
                        ),
                        if (hasKioskChecklist) ...[
                          const SizedBox(height: 14),
                          _buildStepSwitcher(),
                        ],
                        if (showChecklist) ...[
                          const SizedBox(height: 16),
                          _buildKioskChecklist(),
                          const SizedBox(height: 18),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: () => setState(() => _androidStep = 1),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFF59E0B),
                                foregroundColor: const Color(0xFF09090B),
                                padding: EdgeInsets.symmetric(
                                  vertical: spacious ? 16 : 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                textStyle: TextStyle(
                                  fontSize: spacious ? 18 : YahkFont.bodyLg,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: const Text('Next: Web Portal'),
                            ),
                          ),
                        ] else ...[
                          SizedBox(height: spacious ? 8 : 4),
                          Text(
                            "YAHK uses this device's Wi-Fi connection",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: spacious ? 17 : YahkFont.body,
                              color: const Color(0xFF94A3B8),
                            ),
                          ),
                          SizedBox(height: spacious ? 16 : 10),
                          Text(
                            'Continue setup from a browser:',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: spacious ? 17 : YahkFont.body,
                              color: const Color(0xFFCBD5E1),
                            ),
                          ),
                          SizedBox(height: spacious ? 12 : 10),
                          if (portalUrl != null) ...[
                            Container(
                              padding: EdgeInsets.all(spacious ? 12 : 8),
                              decoration: BoxDecoration(
                                color: Colors.white, // theme-exempt: QR code needs a white field
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: QrImageView(
                                data: portalUrl,
                                version: QrVersions.auto,
                                size: qrSize,
                                backgroundColor: Colors.white, // theme-exempt: QR code needs a white field
                              ),
                            ),
                            SizedBox(height: spacious ? 14 : 10),
                          ],
                          Text(
                            portalUrl ?? _noAddressHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: spacious ? 22 : YahkFont.bodyLg,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFFFBBF24),
                            ),
                          ),
                          SizedBox(height: spacious ? 12 : 10),
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: spacious ? 22 : 16,
                              vertical: spacious ? 9 : 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF09090B),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0x26FFFFFF),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'PIN  ',
                                  style: TextStyle(
                                    fontSize: spacious ? 17 : YahkFont.body,
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFF94A3B8),
                                  ),
                                ),
                                Text(
                                  spacedPin,
                                  style: TextStyle(
                                    fontSize: spacious ? 22 : YahkFont.bodyLg,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 3,
                                    color: const Color(0xFFF8FAFC),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: spacious ? 18 : 16),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              onPressed: _finishSetup,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFF59E0B),
                                foregroundColor: const Color(0xFF09090B),
                                padding: EdgeInsets.symmetric(
                                  vertical: spacious ? 18 : 14,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                textStyle: TextStyle(
                                  fontSize: spacious ? 19 : YahkFont.bodyLg,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: const Text('Continue'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    top: yakTopOffset,
                    child: IgnorePointer(
                      child: Image.asset(
                        'branding/yahk-peering.webp',
                        height: yakHeight,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepSwitcher() {
    final s = _kioskStatus;
    final countLabel = s != null
        ? '1. Kiosk Setup (${s.completedCount}/${AndroidKioskSetupStatus.totalCount})'
        : '1. Kiosk Setup';
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF09090B),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _stepTab(label: countLabel, active: _androidStep == 0, onTap: () => setState(() => _androidStep = 0)),
          const SizedBox(width: 4),
          _stepTab(label: '2. Web Portal', active: _androidStep == 1, onTap: () => setState(() => _androidStep = 1)),
        ],
      ),
    );
  }

  Widget _stepTab({required String label, required bool active, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0x26F59E0B) : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: active ? Border.all(color: const Color(0x66FBBF24)) : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active ? const Color(0xFFFBBF24) : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }

  Widget _buildKioskChecklist() {
    final s = _kioskStatus ?? const AndroidKioskSetupStatus();
    final items = <(String key, String title, String subtitle, bool ok, String action)>[
      (
        'isDefaultHome',
        'Default Home App',
        'Stay on YAHK when Home is pressed',
        s.isDefaultHome,
        'Set',
      ),
      (
        'screenSaverOff',
        'Screen Saver Off',
        'Prevent Android from covering the kiosk',
        s.screenSaverOff,
        'Disable',
      ),
      (
        'lockScreenOff',
        'No Lock Screen',
        'Remove PIN or pattern lock on wake',
        s.lockScreenOff,
        'Settings',
      ),
      (
        'batteryUnrestricted',
        'Unrestricted Battery',
        'Keep voice, MQTT, and :8090 alive',
        s.batteryUnrestricted,
        'Allow',
      ),
      (
        'canDrawOverlays',
        'Display Over Other Apps',
        'Bring YAHK back over launched apps',
        s.canDrawOverlays,
        'Allow',
      ),
      (
        'canInstallApps',
        'Install Unknown Apps',
        'Allow self-updates from GitHub/Gitea',
        s.canInstallApps,
        'Allow',
      ),
      (
        'micAndNotifications',
        'Microphone & Notifications',
        'Voice satellite & foreground service',
        s.micAndNotifications,
        'Grant',
      ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _kioskCheckRow(
            title: items[i].$2,
            subtitle: items[i].$3,
            ok: items[i].$4,
            actionLabel: items[i].$5,
            onTap: () => _openKioskSetting(items[i].$1),
          ),
        ],
      ],
    );
  }

  Widget _kioskCheckRow({
    required String title,
    required String subtitle,
    required bool ok,
    required String actionLabel,
    required VoidCallback onTap,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0D12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: ok ? const Color(0x4034D399) : const Color(0x1FFFFFFF),
        ),
      ),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle : Icons.radio_button_unchecked,
            color: ok ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFF8FAFC),
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (ok)
            const Text(
              'Ready',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF34D399),
              ),
            )
          else
            OutlinedButton(
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFBBF24),
                side: const BorderSide(color: Color(0x66FBBF24)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                minimumSize: const Size(72, 34),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(actionLabel),
            ),
        ],
      ),
    );
  }

  Widget _portalAddress() {
    return Container(
      padding: YahkSpacing.allX4,
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Continue setup from a browser:',
            style: TextStyle(fontSize: YahkFont.body, color: Colors.white70),
          ),
          const SizedBox(height: YahkSpacing.x2),
          Text(
            _portalUrl ?? _noAddressHint,
            style: const TextStyle(
              fontSize: YahkFont.title,
              fontWeight: FontWeight.w500,
              color: Color(0xFF646CFF),
            ),
          ),
        ],
      ),
    );
  }

  static const _noAddressHint = "Open this kiosk's IP address, port 8090";

  IconData _signalIcon(int strength) {
    if (strength >= 70) return Icons.signal_wifi_4_bar;
    if (strength >= 50) return Icons.network_wifi_3_bar;
    if (strength >= 30) return Icons.network_wifi_2_bar;
    return Icons.network_wifi_1_bar;
  }
}
