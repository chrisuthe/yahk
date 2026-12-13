import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/theme/yahk_colors.dart';
import '../../config/hub_config.dart';
import '../../screens/settings/wifi_settings.dart';
import '../../services/hostname_service.dart';
import '../../services/local_api_server.dart';
import '../../services/wifi_service.dart';
import '../../utils/device_ip.dart';
import '../framework/plugin_router.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// Resolves the device's primary non-loopback IPv4 address, or null on failure.
///
/// Backed by [lookupDeviceIp] so the Network settings panel can show the
/// address a user types into a browser to reach the web portal. Degrades
/// gracefully — any failure (no network, platform quirk) resolves to null
/// rather than throwing to the UI.
final deviceIpProvider = FutureProvider<String?>((ref) => lookupDeviceIp());

/// Network plugin — third device-category plugin.
///
/// Owns kiosk networking:
///   * Wi-Fi configuration (scan / connect / known networks) — reuses the
///     existing [WifiSettingsSection] bespoke widget for the on-device panel.
///   * Web Portal PIN — read-only display on-device. The PIN comes from
///     [webPinProvider] (regenerated each app launch); the user cannot change
///     it from settings, only consult it.
///   * Device name — the hostname the portal is reachable at as
///     `<name>.local`, renamable on a Pi through [HostnameService]. Both
///     surfaces; the portal reaches it through the `hostname` routes.
///
/// Surface differences:
///   * On-device: full WiFi picker dialog + PIN tile.
///   * Web portal: interactive WiFi UI (Scan / Connect) that calls the legacy
///     `/api/wifi/scan` and `/api/wifi/connect` routes directly; where the OS
///     owns Wi-Fi ([wifiManagedBySystem]) a note replaces it. PIN is
///     omitted on the web — the user already saw it on the kiosk before
///     entering the portal, and the on-device Settings panel shows it for
///     reference.
///
/// The legacy `/api/wifi/*` routes stay in [LocalApiServer] for now rather
/// than moving under `/api/plugin/yahk.network/wifi/*`. Plugin HTTP routes
/// don't yet have a way to reach [wifiServiceProvider] (no ProviderContainer
/// in [PluginRequest]) and rewiring that just for this migration would
/// expand scope. See task plan for the deferred follow-up.
///
/// Status is always [PluginConfigStatus.configured] — network state is
/// runtime, not configuration, so there's nothing for the user to "fill in".
class NetworkPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.network';

  @override
  String get name => 'Network';

  @override
  IconData get icon => Icons.wifi;

  @override
  PluginCategory get category => PluginCategory.device;

  @override
  int get order => 60;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return Consumer(builder: (context, ref, _) {
      final c = context.yahkColors;
      final pin = ref.watch(webPinProvider);
      final ip = ref.watch(deviceIpProvider).asData?.value;
      final ipUrl = ip != null ? 'http://$ip:8090' : null;
      final hostname = ref.watch(hostnameProvider);
      final hostUrl = localPortalUrl(hostname);
      // Prefer the IP URL for the QR — mDNS `.local` is less reliable to scan
      // from a phone — and fall back to the hostname when no IPv4 resolved.
      final qrData = ipUrl ?? hostUrl;
      final urlStyle = TextStyle(color: c.accentText, fontSize: 16);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WifiSettingsSection(),
          const SizedBox(height: 24),
          if (hostname != null) _DeviceNameTile(hostname: hostname),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.language, color: c.textMuted),
            title: Text(
              'Web Interface',
              style: TextStyle(color: c.text),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ipUrl != null) Text(ipUrl, style: urlStyle),
                if (hostUrl != null) Text(hostUrl, style: urlStyle),
                if (qrData == null)
                  Text('No network address yet',
                      style: TextStyle(color: c.textMuted)),
              ],
            ),
          ),
          if (qrData != null) ...[
            const SizedBox(height: 12),
            // White background + padding so the dark modules scan against
            // the true-black AMOLED theme.
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white, // theme-exempt: QR code needs a white field
                borderRadius: BorderRadius.circular(8),
              ),
              child: QrImageView(
                data: qrData,
                version: QrVersions.auto,
                size: 160,
                backgroundColor: Colors.white, // theme-exempt: QR code needs a white field
              ),
            ),
          ],
          const SizedBox(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.pin, color: c.textMuted),
            title: Text(
              'Web Portal PIN',
              style: TextStyle(color: c.text),
            ),
            subtitle: Text(
              pin,
              style: TextStyle(
                color: c.textSecondary,
                fontSize: 18,
                letterSpacing: 4,
              ),
            ),
          ),
        ],
      );
    });
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    router.get('hostname', _hostnameStatus);
    router.post('hostname', _hostnameRename);
  }

  Future<void> _hostnameStatus(PluginRequest req) async {
    final service = req.readProvider(hostnameServiceProvider);
    await req.respondJson({
      'hostname': service.current,
      'canRename': service.canRename,
      'isLinux': service.isLinux,
    });
  }

  /// Gated on the helper being installed: plugin routes are not gated by
  /// visibility, and the portal must not reach for sudo where there is no
  /// rule for it. The name is validated here and again by the helper.
  Future<void> _hostnameRename(PluginRequest req) async {
    final service = req.readProvider(hostnameServiceProvider);
    if (!service.canRename) {
      await req.respondError(409, 'Renaming is not available on this device');
      return;
    }
    final name = req.body['name'];
    if (name is! String) {
      await req.respondError(400, 'Enter a name');
      return;
    }
    final invalid = HostnameService.validate(name);
    if (invalid != null) {
      await req.respondError(400, invalid);
      return;
    }
    final error = await service.rename(name);
    if (error != null) {
      await req.respondError(500, error);
      return;
    }
    final hostname = service.current ?? HostnameService.normalize(name);
    await req.respondJson({
      'hostname': hostname,
      'url': localPortalUrl(hostname),
    });
  }

  @override
  String buildSettingsHtml(WebContext ctx) => _deviceNameHtml + _wifiHtml();

  String _wifiHtml() {
    // Android owns Wi-Fi and a scan would always come back empty; the
    // on-device tile opens the system Wi-Fi page instead.
    if (wifiManagedBySystem) {
      return '''
<div class="field">
  <label>WiFi Networks</label>
  <div class="hint" style="font-size:12px;color:#888">Wi-Fi is managed by Android. Change it on the device under Settings &rarr; Network, which opens Android's Wi-Fi settings.</div>
</div>
''';
    }
    // Note on JS DOM-safety: the script constructs every list-item with
    // createElement + textContent rather than templating SSIDs into an HTML
    // string. SSIDs come from the WifiService scan which uses NetworkManager
    // (untrusted input from nearby APs), so avoiding innerHTML mitigates XSS
    // via crafted SSIDs.
    return '''
<div class="field">
  <label>WiFi Networks</label>
  <div id="wifi-status" style="color:#888;font-style:italic;margin-bottom:8px">Click "Scan" to discover networks.</div>
  <button type="button" id="wifi-scan-btn" style="padding:8px 16px;background:#646cff;color:#fff;border:none;border-radius:6px;cursor:pointer;font-size:13px;margin-bottom:12px">Scan for networks</button>
  <ul id="wifi-list" style="list-style:none;padding:0;margin:0"></ul>
  <div class="hint" style="font-size:11px;color:#666;margin-top:6px">Connection changes apply immediately on the kiosk.</div>
</div>

<script>
(function() {
  const TOKEN = window.__YAHK_BEARER__;
  const statusEl = document.getElementById('wifi-status');
  const listEl = document.getElementById('wifi-list');
  const btn = document.getElementById('wifi-scan-btn');

  function clearList() {
    while (listEl.firstChild) listEl.removeChild(listEl.firstChild);
  }

  btn.addEventListener('click', async () => {
    statusEl.textContent = 'Scanning...';
    clearList();
    btn.disabled = true;
    try {
      const res = await fetch('/api/wifi/scan', {
        headers: { 'Authorization': 'Bearer ' + TOKEN }
      });
      if (!res.ok) throw new Error('scan failed: ' + res.status);
      const data = await res.json();
      const networks = data.networks || [];
      if (networks.length === 0) {
        statusEl.textContent = 'No networks found.';
      } else {
        statusEl.textContent = networks.length + ' networks found';
        networks.forEach(net => {
          const ssid = net.ssid || net.SSID || '';
          const signal = (net.signalStrength != null)
            ? (net.signalStrength + '%')
            : (net.signal || '');
          const li = document.createElement('li');
          li.style.cssText = 'padding:8px 12px;background:#161618;border-radius:6px;margin-bottom:4px;display:flex;align-items:center;gap:8px';
          const ssidSpan = document.createElement('span');
          ssidSpan.style.cssText = 'flex:1;color:#fff';
          ssidSpan.textContent = ssid;
          const signalSpan = document.createElement('span');
          signalSpan.style.cssText = 'color:#888;font-size:11px';
          signalSpan.textContent = signal;
          const connectBtn = document.createElement('button');
          connectBtn.type = 'button';
          connectBtn.dataset.ssid = ssid;
          connectBtn.style.cssText = 'padding:4px 12px;background:#333;color:#e0e0e0;border:none;border-radius:4px;cursor:pointer;font-size:12px';
          connectBtn.textContent = 'Connect';
          connectBtn.addEventListener('click', async (ev) => {
            const target = ev.currentTarget;
            const targetSsid = target.dataset.ssid;
            const password = prompt('Password for ' + targetSsid + ':');
            if (password === null) return;
            target.textContent = 'Connecting...';
            target.disabled = true;
            try {
              const cres = await fetch('/api/wifi/connect', {
                method: 'POST',
                headers: { 'Authorization': 'Bearer ' + TOKEN, 'Content-Type': 'application/json' },
                body: JSON.stringify({ ssid: targetSsid, password: password })
              });
              if (cres.ok) {
                target.textContent = 'Connected';
              } else {
                target.textContent = 'Failed';
                target.disabled = false;
              }
            } catch (e) {
              target.textContent = 'Error';
              target.disabled = false;
            }
          });
          li.appendChild(ssidSpan);
          li.appendChild(signalSpan);
          li.appendChild(connectBtn);
          listEl.appendChild(li);
        });
      }
    } catch (e) {
      statusEl.textContent = 'Scan error: ' + e.message;
    } finally {
      btn.disabled = false;
    }
  });
})();
</script>
''';
  }
}

const _renameUnavailableNote =
    'Renaming needs the hostname helper, which the next update installs.';

/// Device name field for the portal. Server-rendered HTML cannot know the
/// hostname, so it asks the `hostname` route, and stays hidden where there is
/// none (Android). The DOM is filled with textContent, never innerHTML.
const _deviceNameHtml = '''
<div class="field" id="device-name" style="display:none">
  <label for="device-name-input">Device name</label>
  <div style="display:flex;gap:8px;align-items:center">
    <input type="text" id="device-name-input" maxlength="63" autocomplete="off" spellcheck="false" style="flex:1">
    <button type="button" id="device-name-save" style="display:none;padding:8px 16px;background:#646cff;color:#fff;border:none;border-radius:6px;cursor:pointer;font-size:13px">Rename</button>
  </div>
  <div class="hint" id="device-name-note" style="font-size:12px;color:#888;margin-top:6px"></div>
  <div class="hint" id="device-name-error" style="font-size:12px;color:#f87171;margin-top:6px"></div>
</div>
<script>
(function () {
  const box = document.getElementById('device-name');
  const input = document.getElementById('device-name-input');
  const btn = document.getElementById('device-name-save');
  const note = document.getElementById('device-name-note');
  const err = document.getElementById('device-name-error');
  const url = (h) => 'http://' + h + '.local:8090';
  async function request(method, body) {
    const res = await fetch(window.__YAHK_PLUGIN_PREFIX__ + '/hostname', {
      method: method,
      headers: {
        'Authorization': 'Bearer ' + window.__YAHK_BEARER__,
        'Content-Type': 'application/json',
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error || ('Failed: ' + res.status));
    return data;
  }
  async function load() {
    let s;
    try { s = await request('GET'); } catch (e) { return; }
    if (!s.hostname) return;
    input.value = s.hostname;
    box.style.display = '';
    if (s.canRename) {
      btn.style.display = '';
      note.textContent = 'Reachable at ' + url(s.hostname) + '. Renaming changes that address.';
    } else {
      input.disabled = true;
      note.textContent = s.isLinux ? '$_renameUnavailableNote' : 'Reachable at ' + url(s.hostname) + '.';
    }
  }
  btn.addEventListener('click', async () => {
    const name = input.value.trim().toLowerCase();
    err.textContent = '';
    if (!/^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\$/.test(name)) {
      err.textContent = 'Use letters, digits and hyphens, not starting or ending with a hyphen.';
      return;
    }
    btn.disabled = true;
    try {
      const r = await request('POST', { name: name });
      input.value = r.hostname;
      note.textContent = 'Renamed. The portal is now at ' + r.url + '.';
    } catch (e) {
      err.textContent = e.message;
    } finally {
      btn.disabled = false;
    }
  });
  document.addEventListener('DOMContentLoaded', load);
})();
</script>
''';

/// Shows the hostname and, on a Pi with the helper installed, renames it.
class _DeviceNameTile extends ConsumerWidget {
  final String hostname;
  const _DeviceNameTile({required this.hostname});

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final renamed = await showDialog<bool>(
      context: context,
      builder: (_) => _RenameDialog(current: hostname),
    );
    if (renamed == true) ref.invalidate(hostnameProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final service = ref.watch(hostnameServiceProvider);
    final canRename = service.canRename;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.dns, color: c.textMuted),
      title: Text('Device name', style: TextStyle(color: c.text)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(hostname,
              style: TextStyle(color: c.textSecondary, fontSize: 16)),
          if (!canRename && service.isLinux)
            Text(_renameUnavailableNote,
                style: TextStyle(color: c.textMuted, fontSize: 12)),
        ],
      ),
      trailing: canRename
          ? TextButton(
              onPressed: () => _rename(context, ref),
              child: const Text('Rename'),
            )
          : null,
    );
  }
}

class _RenameDialog extends ConsumerStatefulWidget {
  final String current;
  const _RenameDialog({required this.current});

  @override
  ConsumerState<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends ConsumerState<_RenameDialog> {
  late final _name = TextEditingController(text: widget.current);
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final invalid = HostnameService.validate(_name.text);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final error = await ref.read(hostnameServiceProvider).rename(_name.text);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return AlertDialog(
      backgroundColor: c.menu,
      title: Text('Rename device', style: TextStyle(color: c.text)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('device-name'),
                controller: _name,
                autofocus: true,
                maxLength: 63,
                style: TextStyle(color: c.text),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: 'Name',
                  labelStyle: TextStyle(color: c.textMuted),
                  errorText: _error,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'The web portal moves to http://<name>.local:8090. '
                'Letters, digits and hyphens only.',
                style: TextStyle(color: c.textMuted, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
