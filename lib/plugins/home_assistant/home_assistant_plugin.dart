import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../models/ha_entity.dart';
import '../../services/ha_oauth_service.dart';
import '../../services/home_assistant_service.dart';
import '../../widgets/entity_picker_dialog.dart';
import '../framework/connection_status_card.dart';
import '../framework/fields/ha_entity_picker_field.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/select_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';
import 'activity_settings.dart';

/// Home Assistant integration plugin.
///
/// Owns the `haUrl`, `haToken`, `voiceAssistantEntityId`,
/// `pinnedEntityIds` and `activityRules` HubConfig fields. The Controls module
/// (`lib/modules/controls/`) keeps its existing PageView screen and the
/// long-lived [HomeAssistantService]; this plugin only handles the
/// connection settings, voice satellite picker, pinned devices and Home
/// activity rules.
///
/// Surface differences:
///   * On-device: voice satellite is a [SelectSettingField] whose options
///     are populated dynamically from the live HA entity list (any
///     `assist_satellite.*`). Pinned devices opens [EntityPickerDialog].
///   * Web portal: voice satellite renders a searchable [HaEntityPickerField]
///     populated from this plugin's `entities` HTTP route (filtered to
///     `assist_satellite`), with a free-text fallback when HA is unreachable.
///     Pinned devices renders a searchable multi-select that loads the live
///     HA entity list through the same `entities` route (the browser has no
///     HA connection) and persists picks through the `pinned` route.
///
/// Out of scope (stays in the legacy panel for now):
///   * Mic mute toggle (`micMuted`) — lives in the Voice plugin (drives the
///     satellite's HA Mute switch under the hood).
///   * Show voice feedback (`showVoiceFeedback`) — kiosk UI, not HA.
///   * The Controls module's PageView screen.
class HomeAssistantPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.ha';

  @override
  String get name => 'Home Assistant';

  @override
  IconData get icon => Icons.home;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 10;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.haUrl.isEmpty || config.haToken.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    if (config.pinnedEntityIds.isEmpty) {
      // Connection works but the Controls screen would be empty.
      return PluginConfigStatus.partial;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return const _HomeAssistantPanel();
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final linked = ctx.config.haUrl.isNotEmpty && ctx.config.haToken.isNotEmpty;

    final urlHtml = const TextSettingField(
      configPath: 'haUrl',
      label: 'Home Assistant URL',
      hint: 'http://192.168.1.x:8123',
    ).buildHtml(ctx);

    final tokenHtml = const PasswordSettingField(
      configPath: 'haToken',
      label: 'Long-Lived Access Token',
      hint: 'Paste your HA token',
    ).buildHtml(ctx);

    // Searchable picker over the live `assist_satellite.*` entities, served by
    // the shared `entities` route. The free-text input underneath still lets
    // the user paste an id (or leave it blank for MAC auto-detect) when HA is
    // unreachable, matching the on-device dropdown's capability.
    final satelliteHtml = const HaEntityPickerField(
      configPath: 'voiceAssistantEntityId',
      label: 'Voice Assistant Satellite Entity',
      hint: 'assist_satellite.yahk_kiosk (blank = auto-detect)',
      domains: 'assist_satellite',
      emptyLabel: 'Auto-detect (matches this kiosk automatically)',
    ).buildHtml(ctx);

    return _haConnectionHtml(
          linked: linked,
          currentUrl: ctx.config.haUrl,
          urlHtml: urlHtml,
          tokenHtml: tokenHtml,
        ) +
        satelliteHtml +
        _pinnedDevicesHtml(_pinnableDomains.join(',')) +
        activitySettingsHtml(ctx);
  }

  @override
  void registerHttpRoutes(PluginRouter router) {
    registerActivityRoutes(router);

    // GET discover — browse mDNS `_home-assistant._tcp` on the LAN so the user
    // can pick their HA instance in one click instead of typing an IP.
    router.get('discover', (req) async {
      final oauth = req.readProvider(haOAuthServiceProvider);
      final instances = await oauth.discoverInstances();
      await req.respondJson({
        'instances': [for (final i in instances) i.toJson()],
      });
    });

    // POST oauth/start — start IndieAuth OAuth2 sign-in against the chosen HA
    // URL and return the `<haUrl>/auth/authorize?...` redirect URL.
    router.post('oauth/start', (req) async {
      final oauth = req.readProvider(haOAuthServiceProvider);
      final rawUrl = (req.body['haUrl'] as String?) ?? req.config.haUrl;
      final bodyOrigin = (req.body['origin'] as String?)?.trim() ?? '';
      final hostHeader = req.raw.headers.value('host') ?? '';
      final origin = bodyOrigin.isNotEmpty
          ? bodyOrigin
          : (hostHeader.isNotEmpty ? 'http://$hostHeader' : '');
      try {
        await oauth.verifyReachable(rawUrl);
        final started = oauth.startAuth(
          rawHaUrl: rawUrl,
          clientOrigin: origin,
        );
        await req.respondJson({
          'authorizeUrl': started.authorizeUrl,
          'haUrl': started.haUrl,
        });
      } on HaOAuthException catch (e) {
        await req.respondError(400, e.message);
      }
    });

    // GET status — live Home Assistant WebSocket connection state for the web
    // portal status card.
    router.get('status', (req) async {
      final ha = req.readProvider(homeAssistantServiceProvider);
      await req.respondJson({
        'state': ha.isConnected ? 'connected' : 'disconnected',
      });
    });

    // POST disconnect — clear the stored HA token while keeping the URL so
    // re-linking is one click.
    router.post('disconnect', (req) async {
      await req.updateConfig((c) => c.copyWith(haToken: ''));
      await req.respondJson({'status': 'disconnected'});
    });

    // GET entities — the live HA entity list (id + friendly name) shared by the
    // three web pickers: pinned devices, the voice satellite, and night mode.
    // An optional `?domains=a,b,c` query filters to those domains (pinned →
    // pinnable set, voice → `assist_satellite`); no param returns every entity
    // (night mode accepts any). `pinned` carries the currently-pinned ids so
    // the pinned picker can pre-check them. Only the backend can reach the live
    // HA service, so the browser fetches it from here rather than holding an HA
    // connection.
    router.get('entities', (req) async {
      final ha = req.readProvider(homeAssistantServiceProvider);
      final raw = req.raw.uri.queryParameters['domains'];
      final domains = (raw == null || raw.trim().isEmpty)
          ? null
          : raw.split(',').map((d) => d.trim()).where((d) => d.isNotEmpty).toSet();
      await req.respondJson({
        'entities': pickerEntities(ha.entities.values, domains: domains),
        'pinned': req.config.pinnedEntityIds,
      });
    });

    // POST pinned — persist the selected entity ids into pinnedEntityIds via
    // the same notifier an on-device save would use.
    router.post('pinned', (req) async {
      final ids =
          (req.body['ids'] as List?)?.cast<String>() ?? const <String>[];
      await req.updateConfig((c) => c.copyWith(pinnedEntityIds: ids));
      await req.respondJson({'status': 'saved', 'count': ids.length});
    });
  }

  /// Entity domains offered in the pinned-device picker. Mirrors the on-device
  /// [EntityPickerDialog] so the two surfaces show the same set. Passed to the
  /// shared `entities` route as the pinned picker's `domains` filter.
  static const _pinnableDomains = {
    'light',
    'switch',
    'climate',
    'fan',
    'cover',
    'lock',
    'input_boolean',
  };

  /// Shapes the live HA entities into the `{id, name}` list the web pickers
  /// render: sorted by friendly name (matching [EntityPickerDialog]'s on-device
  /// ordering). When [domains] is given, only those entity domains are kept;
  /// when null, every entity is returned (night mode accepts any).
  @visibleForTesting
  static List<Map<String, String>> pickerEntities(
    Iterable<HaEntity> entities, {
    Set<String>? domains,
  }) {
    final list = entities
        .where((e) => domains == null || domains.contains(e.domain))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return [
      for (final e in list) {'id': e.entityId, 'name': e.name},
    ];
  }
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

/// Connection card for Home Assistant: LAN discovery chips, 1-click IndieAuth
/// "Sign in to Home Assistant" button (auto-mints a Long-Lived Access Token),
/// and a collapsible manual token fallback. Collapses behind a `"Connection"` /
/// `"Hide"` toggle when [linked] is true and polls `GET status` for live state.
String _haConnectionHtml({
  required bool linked,
  required String currentUrl,
  required String urlHtml,
  required String tokenHtml,
}) {
  final host = formatHostLabel(currentUrl);
  final escapedHost = _escapeHtml(host);
  final statusDot = linked ? '#4ade80' : '#fbbf24';
  final statusText = linked
      ? (host.isNotEmpty ? 'Connected to $escapedHost' : 'Connected')
      : 'Not linked';
  final ctaLabel =
      linked ? 'Re-link Home Assistant' : 'Sign in to Home Assistant';
  final headerActions = linked
      ? '''<div class="ha-header-actions">
      <button type="button" id="ha-toggle-btn" class="ha-btn-ghost" aria-expanded="false">Connection</button>
      <button type="button" id="ha-disconnect-btn" class="ha-btn-ghost">Disconnect</button>
    </div>'''
      : '';
  final bodyStyle = linked ? ' style="display:none"' : '';

  return '''
<style>
  .ha-banner {
    display: none; padding: 12px 14px; border-radius: 10px;
    margin-bottom: 16px; font-size: 13.5px; line-height: 1.4;
  }
  .ha-banner.ok {
    display: block; background: rgba(74, 222, 128, 0.12);
    border: 1px solid rgba(74, 222, 128, 0.35); color: #86efac;
  }
  .ha-banner.err {
    display: block; background: rgba(248, 113, 113, 0.12);
    border: 1px solid rgba(248, 113, 113, 0.35); color: #fca5a5;
  }
  .ha-card {
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 14px; padding: 18px 20px; margin-bottom: 22px;
  }
  .ha-card-top {
    display: flex; align-items: center; justify-content: space-between;
    gap: 12px; flex-wrap: wrap;
  }
  .ha-header-actions {
    display: inline-flex; align-items: center; gap: 8px; flex-wrap: wrap;
  }
  .ha-body {
    margin-top: 14px; padding-top: 14px;
    border-top: 1px solid var(--rule, rgba(255,255,255,0.08));
  }
  .ha-status-pill {
    display: inline-flex; align-items: center; gap: 8px;
    font-size: 13px; font-weight: 600; color: var(--ink, #f8fafc);
  }
  .ha-status-dot {
    width: 9px; height: 9px; border-radius: 999px; flex-shrink: 0;
  }
  .ha-discover-row {
    margin-bottom: 14px;
  }
  .ha-discover-head {
    display: flex; align-items: center; justify-content: space-between;
    font-size: 12px; color: var(--mute, #94a3b8); margin-bottom: 8px;
  }
  .ha-chips {
    display: flex; flex-wrap: wrap; gap: 8px; min-height: 28px;
    align-items: center;
  }
  .ha-chip {
    display: inline-flex; align-items: center; gap: 6px;
    padding: 6px 12px; border-radius: 999px;
    background: rgba(251, 191, 36, 0.10);
    border: 1px solid rgba(251, 191, 36, 0.28);
    color: var(--amber, #fbbf24); font-size: 12.5px; font-weight: 500;
    cursor: pointer; transition: background 140ms ease, border-color 140ms ease;
  }
  .ha-chip:hover {
    background: rgba(251, 191, 36, 0.18);
    border-color: rgba(251, 191, 36, 0.5);
  }
  .ha-chip-sub { color: var(--mute, #94a3b8); font-weight: 400; font-size: 11.5px; }
  .ha-discover-empty { font-size: 12px; color: #64748b; font-style: italic; }
  .ha-scanning {
    display: inline-flex; align-items: center; gap: 8px;
    padding: 6px 12px; border-radius: 999px;
    background: rgba(251, 191, 36, 0.08);
    border: 1px solid rgba(251, 191, 36, 0.24);
    color: var(--amber, #fbbf24); font-size: 12.5px; font-weight: 500;
  }
  .ha-spinner {
    width: 13px; height: 13px; border-radius: 999px;
    border: 2px solid rgba(251, 191, 36, 0.28);
    border-top-color: var(--amber, #fbbf24);
    animation: ha-spin 0.8s linear infinite;
    flex-shrink: 0;
  }
  @keyframes ha-spin { to { transform: rotate(360deg); } }
  .ha-actions {
    display: flex; align-items: center; gap: 10px; flex-wrap: wrap;
    margin-top: 4px;
  }
  .ha-btn-primary {
    padding: 11px 20px; border-radius: 999px; border: none;
    background: var(--brand-grad, linear-gradient(135deg, #fbbf24 0%, #f59e0b 55%, #f97316 100%));
    color: #09090b; font-weight: 700; font-size: 14px; cursor: pointer;
    box-shadow: 0 6px 20px -6px rgba(245, 158, 11, 0.55);
    transition: transform 140ms ease, filter 140ms ease, opacity 140ms ease;
  }
  .ha-btn-primary:hover:not(:disabled) { transform: translateY(-1px); filter: brightness(1.05); }
  .ha-btn-primary:disabled { opacity: 0.6; cursor: wait; }
  .ha-btn-ghost {
    padding: 6px 12px; border-radius: 8px;
    background: transparent; border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    color: var(--mute, #94a3b8); font-size: 12px; cursor: pointer;
  }
  .ha-btn-ghost:hover { color: #fff; border-color: rgba(255,255,255,0.28); }
  .ha-oauth-error {
    margin-top: 10px; font-size: 12.5px; color: #f87171; min-height: 0;
  }
  .ha-manual-token {
    margin-top: 14px; padding-top: 12px;
    border-top: 1px solid var(--rule, rgba(255,255,255,0.08));
  }
  .ha-manual-token summary {
    cursor: pointer; font-size: 12.5px; color: var(--mute, #94a3b8);
    user-select: none;
  }
  .ha-manual-token summary:hover { color: var(--ink, #f8fafc); }
  .ha-manual-token .field { margin-top: 12px; margin-bottom: 0; }
</style>
<div id="ha-oauth-banner" class="ha-banner" role="status"></div>
<div class="ha-card">
  <div class="ha-card-top">
    <div class="ha-status-pill">
      <span id="ha-status-dot" class="ha-status-dot" style="background:$statusDot;box-shadow:0 0 8px $statusDot"></span>
      <span id="ha-status-text" data-host="$escapedHost">$statusText</span>
    </div>
    $headerActions
  </div>
  <div id="ha-conn-body" class="ha-body"$bodyStyle>
    <div class="ha-discover-row">
      <div class="ha-discover-head">
        <span>Discovered on your network</span>
        <button type="button" id="ha-scan-btn" class="ha-btn-ghost">Scan</button>
      </div>
      <div id="ha-discover-list" class="ha-chips">
        <span class="ha-scanning"><span class="ha-spinner"></span>Scanning your network for Home Assistant…</span>
      </div>
    </div>
    $urlHtml
    <div class="ha-actions">
      <button type="button" id="ha-oauth-btn" class="ha-btn-primary">$ctaLabel</button>
    </div>
    <div id="ha-oauth-error" class="ha-oauth-error"></div>
    <details class="ha-manual-token">
      <summary>Or paste a Long-Lived Access Token manually</summary>
      $tokenHtml
    </details>
  </div>
</div>
<script>${_haConnectionScript(linked: linked)}</script>
''';
}

String _haConnectionScript({required bool linked}) => '''
(function () {
  function init() {
    var banner = document.getElementById('ha-oauth-banner');
    var discoverList = document.getElementById('ha-discover-list');
    var scanBtn = document.getElementById('ha-scan-btn');
    var oauthBtn = document.getElementById('ha-oauth-btn');
    var oauthErr = document.getElementById('ha-oauth-error');
    var toggleBtn = document.getElementById('ha-toggle-btn');
    var connBody = document.getElementById('ha-conn-body');
    var disconnectBtn = document.getElementById('ha-disconnect-btn');
    var urlInput = document.querySelector('input[data-config-path="haUrl"]');
    if (!oauthBtn) return;

    // Show callback status banner from ?ha_linked=1 or ?ha_error=...
    var params = new URLSearchParams(window.location.search);
    if (params.get('ha_linked') === '1') {
      banner.className = 'ha-banner ok';
      banner.textContent = 'Connected to Home Assistant! A long-lived access token was created and saved.';
      params.delete('ha_linked');
      var cleanUrl = window.location.pathname + (params.toString() ? '?' + params.toString() : '');
      window.history.replaceState({}, '', cleanUrl);
    } else if (params.get('ha_error')) {
      banner.className = 'ha-banner err';
      banner.textContent = params.get('ha_error');
      params.delete('ha_error');
      var cleanErrUrl = window.location.pathname + (params.toString() ? '?' + params.toString() : '');
      window.history.replaceState({}, '', cleanErrUrl);
    }

    var scanStarted = false;
    function runScan() {
      scanStarted = true;
      if (!discoverList) return;
      discoverList.textContent = '';
      var scanning = document.createElement('span');
      scanning.className = 'ha-scanning';
      var spinner = document.createElement('span');
      spinner.className = 'ha-spinner';
      scanning.appendChild(spinner);
      scanning.appendChild(document.createTextNode('Scanning your network for Home Assistant…'));
      discoverList.appendChild(scanning);
      if (scanBtn) {
        scanBtn.disabled = true;
        scanBtn.textContent = 'Scanning…';
      }

      yahk.action('discover').then(function (data) {
        var instances = (data && data.instances) || [];
        discoverList.textContent = '';
        if (!instances.length) {
          var empty = document.createElement('span');
          empty.className = 'ha-discover-empty';
          empty.textContent = 'No Home Assistant instances found via mDNS — enter your URL below.';
          discoverList.appendChild(empty);
          return;
        }
        instances.forEach(function (inst) {
          var chip = document.createElement('button');
          chip.type = 'button';
          chip.className = 'ha-chip';
          var nm = document.createElement('span');
          nm.textContent = inst.name || 'Home Assistant';
          var sub = document.createElement('span');
          sub.className = 'ha-chip-sub';
          sub.textContent = inst.url;
          chip.appendChild(nm);
          chip.appendChild(sub);
          chip.addEventListener('click', function () {
            if (urlInput) {
              urlInput.value = inst.url;
              yahk.save('haUrl', inst.url);
            }
          });
          discoverList.appendChild(chip);
        });
      }).catch(function () {
        discoverList.textContent = '';
        var fail = document.createElement('span');
        fail.className = 'ha-discover-empty';
        fail.textContent = 'Auto-discovery unavailable — enter your URL below.';
        discoverList.appendChild(fail);
      }).finally(function () {
        if (scanBtn) {
          scanBtn.disabled = false;
          scanBtn.textContent = 'Scan';
        }
      });
    }

    if (scanBtn) scanBtn.addEventListener('click', runScan);
    ${linked ? '' : 'runScan();'}

    if (toggleBtn && connBody) {
      toggleBtn.addEventListener('click', function () {
        var open = connBody.style.display === 'none';
        connBody.style.display = open ? '' : 'none';
        toggleBtn.textContent = open ? 'Hide' : 'Connection';
        toggleBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
        if (open && !scanStarted) runScan();
      });
    }

    ${linked ? '''
    var statusDot = document.getElementById('ha-status-dot');
    var statusText = document.getElementById('ha-status-text');
    if (statusDot && statusText) {
      var host = statusText.getAttribute('data-host') || '';
      yahk.action('status').then(function (data) {
        var st = data && data.state;
        if (st === 'connected') {
          statusDot.style.background = '#4ade80';
          statusDot.style.boxShadow = '0 0 8px #4ade80';
          statusText.textContent = host ? 'Connected to ' + host : 'Connected';
        } else if (st === 'connecting') {
          statusDot.style.background = '#fbbf24';
          statusDot.style.boxShadow = '0 0 8px #fbbf24';
          statusText.textContent = host ? 'Connecting to ' + host + '…' : 'Connecting…';
        } else if (st === 'disconnected') {
          statusDot.style.background = '#f87171';
          statusDot.style.boxShadow = '0 0 8px #f87171';
          statusText.textContent = host ? 'Disconnected — ' + host : 'Disconnected';
        }
      }).catch(function () {});
    }
    ''' : ''}

    var origLabel = oauthBtn.textContent;
    var navFallbackTimer = null;
    function resetOauthBtn() {
      if (navFallbackTimer) {
        clearTimeout(navFallbackTimer);
        navFallbackTimer = null;
      }
      oauthBtn.disabled = false;
      oauthBtn.textContent = origLabel;
    }
    window.addEventListener('pageshow', resetOauthBtn);

    oauthBtn.addEventListener('click', function () {
      oauthErr.textContent = '';
      var haUrl = urlInput ? urlInput.value.trim() : '';
      if (!haUrl) {
        oauthErr.textContent = 'Enter your Home Assistant URL or select a discovered server above.';
        if (urlInput) urlInput.focus();
        return;
      }
      oauthBtn.disabled = true;
      oauthBtn.textContent = 'Checking Home Assistant…';
      fetch(window.__YAHK_PLUGIN_PREFIX__ + '/oauth/start', {
        method: 'POST',
        headers: {
          'Authorization': 'Bearer ' + window.__YAHK_BEARER__,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ haUrl: haUrl, origin: window.location.origin }),
      }).then(function (res) {
        return res.json().then(function (data) {
          if (!res.ok) throw new Error((data && data.error) || 'Could not start sign-in');
          return data;
        });
      }).then(function (data) {
        oauthBtn.textContent = 'Redirecting to Home Assistant…';
        navFallbackTimer = setTimeout(function () {
          resetOauthBtn();
          oauthErr.textContent = 'Could not open Home Assistant in this browser — check the URL and try again.';
        }, 6000);
        window.location.href = data.authorizeUrl;
      }).catch(function (err) {
        oauthErr.textContent = (err && err.message) || 'Could not start Home Assistant sign-in.';
        resetOauthBtn();
      });
    });

    if (disconnectBtn) {
      disconnectBtn.addEventListener('click', function () {
        disconnectBtn.disabled = true;
        yahk.action('disconnect', {}).then(function () {
          window.location.reload();
        }).catch(function () {
          disconnectBtn.disabled = false;
        });
      });
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
''';

/// Web pinned-device picker: a searchable checkbox list bound to
/// `pinnedEntityIds`. The container carries `data-config-path="pinnedEntityIds"`
/// as the web-parity ledger marker (see `web_parity_guard_test`); persistence
/// runs through the plugin's `pinned` route, not the generic config auto-save,
/// so the marker lives on the (non-input) `<div>` the auto-binder ignores.
/// [domains] is the comma-separated pinnable-domain filter passed to the shared
/// `entities` route (read from `data-domains` by the script below).
String _pinnedDevicesHtml(String domains) => '''
<div class="field" data-config-path="pinnedEntityIds" data-domains="$domains">
  <label>Pinned Devices</label>
  <input type="text" id="ha-pinned-search" placeholder="Search entities…" autocomplete="off">
  <div id="ha-pinned-list" style="margin-top:8px"></div>
  <div id="ha-pinned-status" style="font-size:11px;color:#666;margin-top:6px"></div>
</div>
<script>$_pinnedDevicesScript</script>
''';

const _pinnedDevicesScript = r'''
(function () {
  function init() {
    var list = document.getElementById('ha-pinned-list');
    var search = document.getElementById('ha-pinned-search');
    var status = document.getElementById('ha-pinned-status');
    if (!list) return;
    var all = [];
    var selected = new Set();
    var saveTimer = null;

    function save() {
      if (saveTimer) clearTimeout(saveTimer);
      saveTimer = setTimeout(function () {
        yahk.action('pinned', { ids: Array.from(selected) })
          .then(function () { status.textContent = selected.size + ' selected'; })
          .catch(function () { status.textContent = 'Save failed'; });
      }, 400);
    }

    function render() {
      var q = (search.value || '').toLowerCase();
      list.textContent = '';
      var shown = all.filter(function (e) {
        return e.name.toLowerCase().indexOf(q) >= 0 ||
               e.id.toLowerCase().indexOf(q) >= 0;
      });
      if (!shown.length) {
        var empty = document.createElement('div');
        empty.style.cssText = 'color:#666;font-style:italic;padding:8px 0';
        empty.textContent = all.length
          ? 'No matches.'
          : 'No entities available. Is Home Assistant connected?';
        list.appendChild(empty);
        return;
      }
      shown.forEach(function (e) {
        var row = document.createElement('label');
        row.style.cssText = 'display:flex;align-items:center;gap:10px;padding:8px 10px;background:#161618;border-radius:6px;margin-bottom:4px;cursor:pointer';
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = selected.has(e.id);
        cb.addEventListener('change', function () {
          if (cb.checked) selected.add(e.id); else selected.delete(e.id);
          save();
        });
        var txt = document.createElement('div');
        var nm = document.createElement('div');
        nm.textContent = e.name;
        var id = document.createElement('div');
        id.textContent = e.id;
        id.style.cssText = 'font-size:11px;color:#777';
        txt.appendChild(nm);
        txt.appendChild(id);
        row.appendChild(cb);
        row.appendChild(txt);
        list.appendChild(row);
      });
    }

    search.addEventListener('input', render);
    status.textContent = 'Loading…';
    var field = document.querySelector('[data-config-path="pinnedEntityIds"]');
    var domains = (field && field.dataset.domains) || '';
    yahk.action('entities?domains=' + domains).then(function (data) {
      all = data.entities || [];
      selected = new Set(data.pinned || []);
      status.textContent = selected.size + ' selected';
      render();
    }).catch(function () {
      status.textContent = 'Failed to load entities';
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
''';

class _HomeAssistantPanel extends ConsumerWidget {
  const _HomeAssistantPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(hubConfigProvider);
    final ha = ref.watch(homeAssistantServiceProvider);

    // Dynamic voice satellite options from the live HA entity list.
    final assistEntities = ha.entities.values
        .where((e) => e.entityId.startsWith('assist_satellite.'))
        .toList()
      ..sort((a, b) => a.entityId.compareTo(b.entityId));
    final voiceOptions = <String, String>{
      '': "Auto-detect (match this Pi's MAC)",
      for (final e in assistEntities)
        e.entityId:
            '${e.name.isNotEmpty ? e.name : e.entityId} (${e.entityId})',
    };
    // If the saved value isn't in the live list (HA still loading, or
    // entity went away), include it so the dropdown doesn't crash on a
    // missing key.
    final current = config.voiceAssistantEntityId;
    if (current.isNotEmpty && !voiceOptions.containsKey(current)) {
      voiceOptions[current] = current;
    }

    final configured = config.haUrl.isNotEmpty && config.haToken.isNotEmpty;
    final liveConnected =
        ref.watch(haConnectedProvider).valueOrNull ?? ha.isConnected;
    final cardState = !configured
        ? ConnectionCardState.notConfigured
        : (liveConnected
            ? ConnectionCardState.connected
            : ConnectionCardState.disconnected);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConnectionStatusCard(
          state: cardState,
          url: config.haUrl,
          fields: [
            const TextSettingField(
              configPath: 'haUrl',
              label: 'Home Assistant URL',
              hint: 'http://192.168.1.x:8123',
            ).buildWidget(ref),
            const PasswordSettingField(
              configPath: 'haToken',
              label: 'Long-Lived Access Token',
              hint: 'Paste your HA token',
            ).buildWidget(ref),
          ],
          onDisconnect: () => ref
              .read(hubConfigProvider.notifier)
              .update((c) => c.copyWith(haToken: '')),
        ),
        const SizedBox(height: YahkSpacing.x3),
        SelectSettingField(
          configPath: 'voiceAssistantEntityId',
          label: 'Voice Assistant Satellite',
          options: voiceOptions,
        ).buildWidget(ref),
        const SizedBox(height: 16),
        _PinnedEntitiesRow(pinnedCount: config.pinnedEntityIds.length),
        const SizedBox(height: 16),
        const ActivitySettings(),
      ],
    );
  }
}

/// Pinned-entity row: shows the current count and an "Edit" button that
/// opens the shared [EntityPickerDialog]. The dialog itself writes the
/// new list back to HubConfig.
class _PinnedEntitiesRow extends ConsumerWidget {
  final int pinnedCount;
  const _PinnedEntitiesRow({required this.pinnedCount});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final label = pinnedCount == 0
        ? 'No devices selected'
        : '$pinnedCount device${pinnedCount == 1 ? "" : "s"}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Pinned Devices',
            style: TextStyle(color: c.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 4),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.devices, color: c.textMuted),
            title: Text(
              label,
              style: TextStyle(color: c.text),
            ),
            trailing: ElevatedButton.icon(
              icon: const Icon(Icons.edit, size: 16),
              label: const Text('Edit'),
              onPressed: () => showDialog<List<String>>(
                context: context,
                builder: (_) => const EntityPickerDialog(),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: c.accentFill,
                foregroundColor: c.onAccent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
