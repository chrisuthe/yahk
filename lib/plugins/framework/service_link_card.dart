import '../../config/hub_config.dart';

/// Builds a human-friendly token/API-key label for this kiosk
/// (e.g. `"YAHK (entryYAHK)"` or `"YAHK"`).
String yahkDeviceTokenName(HubConfig config) {
  for (final candidate in [
    config.mqttDeviceName,
    config.sendspinPlayerName,
    config.voiceSatelliteName,
    config.dlnaRendererName,
  ]) {
    final trimmed = candidate.trim();
    if (trimmed.isNotEmpty) return 'YAHK ($trimmed)';
  }
  return 'YAHK';
}

/// Formats a raw server URL into a compact `host` or `host:port` label for
/// connection status headers, falling back to the trimmed raw string when
/// parsing fails or yields no host.
String formatHostLabel(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  final parsed = Uri.tryParse(trimmed);
  if (parsed != null && parsed.host.isNotEmpty) {
    return parsed.hasPort ? '${parsed.host}:${parsed.port}' : parsed.host;
  }
  return trimmed;
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

const _slcBaseStyles = '''
  .slc-card {
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 14px; padding: 18px 20px; margin-bottom: 22px;
  }
  .slc-card-top {
    display: flex; align-items: center; justify-content: space-between;
    gap: 12px; flex-wrap: wrap;
  }
  .slc-status-pill {
    display: inline-flex; align-items: center; gap: 8px;
    font-size: 13px; font-weight: 600; color: var(--ink, #f8fafc);
  }
  .slc-status-dot {
    width: 9px; height: 9px; border-radius: 999px; flex-shrink: 0;
  }
  .slc-header-actions {
    display: inline-flex; align-items: center; gap: 8px; flex-wrap: wrap;
  }
  .slc-body {
    margin-top: 14px; padding-top: 14px;
    border-top: 1px solid var(--rule, rgba(255,255,255,0.08));
  }
  .slc-btn-ghost {
    padding: 6px 12px; border-radius: 8px;
    background: transparent; border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    color: var(--mute, #94a3b8); font-size: 12px; cursor: pointer;
  }
  .slc-btn-ghost:hover { color: #fff; border-color: rgba(255,255,255,0.28); }
  .slc-btn-ghost:disabled { opacity: 0.5; cursor: default; }
''';

/// Renders a reusable AMOLED YAHK sign-in & link card for self-hosted services
/// (Immich, Mealie, Music Assistant).
///
/// Keeps [urlHtml] and [tokenHtml] in the DOM with their original
/// `data-config-path` markers so auto-save and `web_parity_guard_test` stay
/// intact, while collapsing connection details when [linked] is true.
String buildServiceLinkCardHtml({
  required String idPrefix,
  required String serviceName,
  required bool linked,
  required String urlConfigPath,
  required String urlHtml,
  required String tokenHtml,
  required String usernameLabel,
  required String usernameHint,
  required String manualSummary,
  String currentUrl = '',
  bool supportsDiscover = false,
  bool supportsLiveStatus = false,
}) {
  final host = formatHostLabel(currentUrl);
  final escapedHost = _escapeHtml(host);
  final statusDot = linked ? '#4ade80' : '#fbbf24';
  final statusText = linked
      ? (host.isNotEmpty ? 'Connected to $escapedHost' : 'Connected')
      : 'Not linked';
  final ctaLabel =
      linked ? 'Re-link $serviceName' : 'Sign in to $serviceName';
  final headerActions = linked
      ? '''<div class="slc-header-actions">
      <button type="button" id="$idPrefix-toggle-btn" class="slc-btn-ghost" aria-expanded="false">Connection</button>
      <button type="button" id="$idPrefix-disconnect-btn" class="slc-btn-ghost">Disconnect</button>
    </div>'''
      : '';
  final bodyStyle = linked ? ' style="display:none"' : '';
  final discoverBlock = supportsDiscover
      ? '''
  <div class="slc-discover-row">
    <div class="slc-discover-head">
      <span>Discovered on your network</span>
      <button type="button" id="$idPrefix-scan-btn" class="slc-btn-ghost">Scan</button>
    </div>
    <div id="$idPrefix-discover-list" class="slc-chips">
      <span class="slc-scanning"><span class="slc-spinner"></span>Scanning your network for $serviceName…</span>
    </div>
  </div>'''
      : '';

  return '''
<style>
$_slcBaseStyles
  .slc-banner {
    display: none; padding: 12px 14px; border-radius: 10px;
    margin-bottom: 16px; font-size: 13.5px; line-height: 1.4;
  }
  .slc-banner.ok {
    display: block; background: rgba(74, 222, 128, 0.12);
    border: 1px solid rgba(74, 222, 128, 0.35); color: #86efac;
  }
  .slc-discover-row { margin-bottom: 14px; }
  .slc-discover-head {
    display: flex; align-items: center; justify-content: space-between;
    font-size: 12px; color: var(--mute, #94a3b8); margin-bottom: 8px;
  }
  .slc-chips {
    display: flex; flex-wrap: wrap; gap: 8px; min-height: 28px;
    align-items: center;
  }
  .slc-chip {
    display: inline-flex; align-items: center; gap: 6px;
    padding: 6px 12px; border-radius: 999px;
    background: rgba(251, 191, 36, 0.10);
    border: 1px solid rgba(251, 191, 36, 0.28);
    color: var(--amber, #fbbf24); font-size: 12.5px; font-weight: 500;
    cursor: pointer; transition: background 140ms ease, border-color 140ms ease;
  }
  .slc-chip:hover {
    background: rgba(251, 191, 36, 0.18);
    border-color: rgba(251, 191, 36, 0.5);
  }
  .slc-chip-sub { color: var(--mute, #94a3b8); font-weight: 400; font-size: 11.5px; }
  .slc-discover-empty { font-size: 12px; color: #64748b; font-style: italic; }
  .slc-scanning {
    display: inline-flex; align-items: center; gap: 8px;
    padding: 6px 12px; border-radius: 999px;
    background: rgba(251, 191, 36, 0.08);
    border: 1px solid rgba(251, 191, 36, 0.24);
    color: var(--amber, #fbbf24); font-size: 12.5px; font-weight: 500;
  }
  .slc-spinner {
    width: 13px; height: 13px; border-radius: 999px;
    border: 2px solid rgba(251, 191, 36, 0.28);
    border-top-color: var(--amber, #fbbf24);
    animation: slc-spin 0.8s linear infinite;
    flex-shrink: 0;
  }
  @keyframes slc-spin { to { transform: rotate(360deg); } }
  .slc-creds {
    display: grid; grid-template-columns: 1fr 1fr; gap: 12px;
    margin-bottom: 12px;
  }
  @media (max-width: 640px) { .slc-creds { grid-template-columns: 1fr; } }
  .slc-creds .field { margin-bottom: 0; }
  .slc-actions {
    display: flex; align-items: center; gap: 12px; flex-wrap: wrap;
    margin-top: 6px;
  }
  .slc-btn-primary {
    padding: 11px 20px; border-radius: 999px; border: none;
    background: var(--brand-grad, linear-gradient(135deg, #fbbf24 0%, #f59e0b 55%, #f97316 100%));
    color: #09090b; font-weight: 700; font-size: 14px; cursor: pointer;
    box-shadow: 0 6px 20px -6px rgba(245, 158, 11, 0.55);
    transition: transform 140ms ease, filter 140ms ease, opacity 140ms ease;
  }
  .slc-btn-primary:hover:not(:disabled) { transform: translateY(-1px); filter: brightness(1.05); }
  .slc-btn-primary:disabled { opacity: 0.6; cursor: wait; }
  .slc-note {
    font-size: 11.5px; color: #64748b; margin-top: 8px; line-height: 1.4;
  }
  .slc-error {
    margin-top: 10px; font-size: 12.5px; color: #f87171;
  }
  .slc-manual {
    margin-top: 14px; padding-top: 12px;
    border-top: 1px solid var(--rule, rgba(255,255,255,0.08));
  }
  .slc-manual summary {
    cursor: pointer; font-size: 12.5px; color: var(--mute, #94a3b8);
    user-select: none;
  }
  .slc-manual summary:hover { color: var(--ink, #f8fafc); }
  .slc-manual .field { margin-top: 12px; margin-bottom: 0; }
</style>
<div id="$idPrefix-link-banner" class="slc-banner" role="status"></div>
<div class="slc-card">
  <div class="slc-card-top">
    <div class="slc-status-pill">
      <span id="$idPrefix-status-dot" class="slc-status-dot" style="background:$statusDot;box-shadow:0 0 8px $statusDot"></span>
      <span id="$idPrefix-status-text" data-host="$escapedHost">$statusText</span>
    </div>
    $headerActions
  </div>
  <div id="$idPrefix-conn-body" class="slc-body"$bodyStyle>
    $discoverBlock
    $urlHtml
    <div class="slc-creds">
      <div class="field">
        <label for="$idPrefix-login-user">$usernameLabel</label>
        <input type="text" id="$idPrefix-login-user" placeholder="$usernameHint" autocomplete="username" data-no-auto-save>
      </div>
      <div class="field">
        <label for="$idPrefix-login-pass">Password</label>
        <input type="password" id="$idPrefix-login-pass" placeholder="Password" autocomplete="current-password" data-no-auto-save>
      </div>
    </div>
    <div class="slc-actions">
      <button type="button" id="$idPrefix-link-btn" class="slc-btn-primary">$ctaLabel</button>
    </div>
    <div class="slc-note">Your password is used once to create a dedicated YAHK token and is never saved.</div>
    <div id="$idPrefix-link-error" class="slc-error"></div>
    <details class="slc-manual">
      <summary>$manualSummary</summary>
      $tokenHtml
    </details>
  </div>
</div>
<script>${_serviceLinkScript(
    idPrefix: idPrefix,
    serviceName: serviceName,
    linked: linked,
    urlConfigPath: urlConfigPath,
    supportsDiscover: supportsDiscover,
    supportsLiveStatus: supportsLiveStatus,
  )}</script>
''';
}

/// Renders a lightweight collapsible connection card for credential-only
/// integrations (Frigate, UniFi Protect, MQTT) in the same `.slc-card` style.
///
/// Keeps all inputs inside [fieldsHtml] present in the DOM when collapsed so
/// auto-save and `web_parity_guard_test` stay intact.
String buildConnectionCardHtml({
  required String idPrefix,
  required bool configured,
  required String currentUrl,
  required String fieldsHtml,
  bool supportsLiveStatus = false,
  bool showDisconnect = true,
}) {
  final host = formatHostLabel(currentUrl);
  final escapedHost = _escapeHtml(host);
  final statusDot = configured ? '#4ade80' : '#fbbf24';
  final statusText = configured
      ? (host.isNotEmpty ? 'Connected to $escapedHost' : 'Connected')
      : 'Not configured';
  final disconnectBtn = showDisconnect
      ? '<button type="button" id="$idPrefix-disconnect-btn" class="slc-btn-ghost">Disconnect</button>'
      : '';
  final headerActions = configured
      ? '''<div class="slc-header-actions">
      <button type="button" id="$idPrefix-toggle-btn" class="slc-btn-ghost" aria-expanded="false">Connection</button>
      $disconnectBtn
    </div>'''
      : '';
  final bodyStyle = configured ? ' style="display:none"' : '';

  return '''
<style>
$_slcBaseStyles
</style>
<div class="slc-card">
  <div class="slc-card-top">
    <div class="slc-status-pill">
      <span id="$idPrefix-status-dot" class="slc-status-dot" style="background:$statusDot;box-shadow:0 0 8px $statusDot"></span>
      <span id="$idPrefix-status-text" data-host="$escapedHost">$statusText</span>
    </div>
    $headerActions
  </div>
  <div id="$idPrefix-conn-body" class="slc-body"$bodyStyle>
    $fieldsHtml
  </div>
</div>
<script>${_connectionCardScript(
    idPrefix: idPrefix,
    configured: configured,
    supportsLiveStatus: supportsLiveStatus,
  )}</script>
''';
}

String _liveStatusSnippet(String idPrefix) => '''
    var statusDot = document.getElementById('$idPrefix-status-dot');
    var statusText = document.getElementById('$idPrefix-status-text');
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
''';

String _connectionCardScript({
  required String idPrefix,
  required bool configured,
  required bool supportsLiveStatus,
}) {
  return '''
(function () {
  function init() {
    var toggleBtn = document.getElementById('$idPrefix-toggle-btn');
    var connBody = document.getElementById('$idPrefix-conn-body');
    var disconnectBtn = document.getElementById('$idPrefix-disconnect-btn');

    if (toggleBtn && connBody) {
      toggleBtn.addEventListener('click', function () {
        var open = connBody.style.display === 'none';
        connBody.style.display = open ? '' : 'none';
        toggleBtn.textContent = open ? 'Hide' : 'Connection';
        toggleBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
      });
    }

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

    ${supportsLiveStatus && configured ? _liveStatusSnippet(idPrefix) : ''}
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
''';
}

String _serviceLinkScript({
  required String idPrefix,
  required String serviceName,
  required bool linked,
  required String urlConfigPath,
  required bool supportsDiscover,
  required bool supportsLiveStatus,
}) {
  return '''
(function () {
  function init() {
    var banner = document.getElementById('$idPrefix-link-banner');
    var userInput = document.getElementById('$idPrefix-login-user');
    var passInput = document.getElementById('$idPrefix-login-pass');
    var linkBtn = document.getElementById('$idPrefix-link-btn');
    var errEl = document.getElementById('$idPrefix-link-error');
    var toggleBtn = document.getElementById('$idPrefix-toggle-btn');
    var connBody = document.getElementById('$idPrefix-conn-body');
    var disconnectBtn = document.getElementById('$idPrefix-disconnect-btn');
    var urlInput = document.querySelector('input[data-config-path="$urlConfigPath"]');
    if (!linkBtn) return;

    var params = new URLSearchParams(window.location.search);
    if (params.get('${idPrefix}_linked') === '1') {
      banner.className = 'slc-banner ok';
      banner.textContent = 'Connected to $serviceName! A dedicated YAHK token was created and saved.';
      params.delete('${idPrefix}_linked');
      var clean = window.location.pathname + (params.toString() ? '?' + params.toString() : '');
      window.history.replaceState({}, '', clean);
    }

    var scanStarted = false;
    ${supportsDiscover ? '''
    var discoverList = document.getElementById('$idPrefix-discover-list');
    var scanBtn = document.getElementById('$idPrefix-scan-btn');
    function runScan() {
      scanStarted = true;
      if (!discoverList) return;
      discoverList.textContent = '';
      var scanning = document.createElement('span');
      scanning.className = 'slc-scanning';
      var spinner = document.createElement('span');
      spinner.className = 'slc-spinner';
      scanning.appendChild(spinner);
      scanning.appendChild(document.createTextNode('Scanning your network for $serviceName…'));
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
          empty.className = 'slc-discover-empty';
          empty.textContent = 'No $serviceName servers found via mDNS — enter your URL below.';
          discoverList.appendChild(empty);
          return;
        }
        instances.forEach(function (inst) {
          var chip = document.createElement('button');
          chip.type = 'button';
          chip.className = 'slc-chip';
          var nm = document.createElement('span');
          nm.textContent = inst.name || '$serviceName';
          var sub = document.createElement('span');
          sub.className = 'slc-chip-sub';
          sub.textContent = inst.url;
          chip.appendChild(nm);
          chip.appendChild(sub);
          chip.addEventListener('click', function () {
            if (urlInput) {
              urlInput.value = inst.url;
              yahk.save('$urlConfigPath', inst.url);
            }
          });
          discoverList.appendChild(chip);
        });
      }).catch(function () {
        discoverList.textContent = '';
        var fail = document.createElement('span');
        fail.className = 'slc-discover-empty';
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
    ''' : ''}

    if (toggleBtn && connBody) {
      toggleBtn.addEventListener('click', function () {
        var open = connBody.style.display === 'none';
        connBody.style.display = open ? '' : 'none';
        toggleBtn.textContent = open ? 'Hide' : 'Connection';
        toggleBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
        ${supportsDiscover ? 'if (open && !scanStarted) runScan();' : ''}
      });
    }

    ${supportsLiveStatus && linked ? _liveStatusSnippet(idPrefix) : ''}

    var origLabel = linkBtn.textContent;
    function submitLink() {
      errEl.textContent = '';
      var url = urlInput ? urlInput.value.trim() : '';
      var username = userInput ? userInput.value.trim() : '';
      var password = passInput ? passInput.value : '';
      if (!url) {
        errEl.textContent = 'Enter your $serviceName URL first.';
        if (urlInput) urlInput.focus();
        return;
      }
      if (!username || !password) {
        errEl.textContent = 'Enter your $serviceName credentials.';
        if (!username && userInput) userInput.focus();
        else if (passInput) passInput.focus();
        return;
      }
      linkBtn.disabled = true;
      linkBtn.textContent = 'Signing in…';
      fetch(window.__YAHK_PLUGIN_PREFIX__ + '/link', {
        method: 'POST',
        headers: {
          'Authorization': 'Bearer ' + window.__YAHK_BEARER__,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ url: url, username: username, password: password }),
      }).then(function (res) {
        return res.json().then(function (data) {
          if (!res.ok) throw new Error((data && data.error) || 'Sign-in failed');
          return data;
        });
      }).then(function () {
        if (passInput) passInput.value = '';
        var next = new URL(window.location.href);
        next.searchParams.set('${idPrefix}_linked', '1');
        window.location.replace(next.toString());
      }).catch(function (err) {
        errEl.textContent = (err && err.message) || 'Could not sign in to $serviceName.';
        linkBtn.disabled = false;
        linkBtn.textContent = origLabel;
      });
    }

    linkBtn.addEventListener('click', submitLink);
    [userInput, passInput].forEach(function (el) {
      if (!el) return;
      el.addEventListener('keydown', function (e) {
        if (e.key === 'Enter') {
          e.preventDefault();
          submitLink();
        }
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
}
