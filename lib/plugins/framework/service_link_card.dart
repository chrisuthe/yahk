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

/// Renders a reusable AMOLED YAHK sign-in & link card for self-hosted services
/// (Immich, Mealie, Music Assistant).
///
/// Keeps [urlHtml] and [tokenHtml] in the DOM with their original
/// `data-config-path` markers so auto-save and `web_parity_guard_test` stay
/// intact, while making credential sign-in (minting a dedicated API key/token
/// and discarding the password) the primary workflow.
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
  bool supportsDiscover = false,
}) {
  final statusDot = linked ? '#4ade80' : '#fbbf24';
  final statusText = linked ? 'Connected' : 'Not linked';
  final ctaLabel =
      linked ? 'Re-link $serviceName' : 'Sign in to $serviceName';
  final disconnectBtn = linked
      ? '<button type="button" id="$idPrefix-disconnect-btn" class="slc-btn-ghost">Disconnect</button>'
      : '';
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
  .slc-banner {
    display: none; padding: 12px 14px; border-radius: 10px;
    margin-bottom: 16px; font-size: 13.5px; line-height: 1.4;
  }
  .slc-banner.ok {
    display: block; background: rgba(74, 222, 128, 0.12);
    border: 1px solid rgba(74, 222, 128, 0.35); color: #86efac;
  }
  .slc-card {
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 14px; padding: 18px 20px; margin-bottom: 22px;
  }
  .slc-card-top {
    display: flex; align-items: center; justify-content: space-between;
    gap: 12px; margin-bottom: 14px; flex-wrap: wrap;
  }
  .slc-status-pill {
    display: inline-flex; align-items: center; gap: 8px;
    font-size: 13px; font-weight: 600; color: var(--ink, #f8fafc);
  }
  .slc-status-dot {
    width: 9px; height: 9px; border-radius: 999px; background: $statusDot;
    box-shadow: 0 0 8px $statusDot;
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
  .slc-btn-ghost {
    padding: 6px 12px; border-radius: 8px;
    background: transparent; border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    color: var(--mute, #94a3b8); font-size: 12px; cursor: pointer;
  }
  .slc-btn-ghost:hover { color: #fff; border-color: rgba(255,255,255,0.28); }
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
      <span class="slc-status-dot"></span>
      <span>$statusText</span>
    </div>
    $disconnectBtn
  </div>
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
<script>${_serviceLinkScript(
    idPrefix: idPrefix,
    serviceName: serviceName,
    urlConfigPath: urlConfigPath,
    supportsDiscover: supportsDiscover,
  )}</script>
''';
}

String _serviceLinkScript({
  required String idPrefix,
  required String serviceName,
  required String urlConfigPath,
  required bool supportsDiscover,
}) {
  return '''
(function () {
  function init() {
    var banner = document.getElementById('$idPrefix-link-banner');
    var userInput = document.getElementById('$idPrefix-login-user');
    var passInput = document.getElementById('$idPrefix-login-pass');
    var linkBtn = document.getElementById('$idPrefix-link-btn');
    var errEl = document.getElementById('$idPrefix-link-error');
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

    ${supportsDiscover ? '''
    var discoverList = document.getElementById('$idPrefix-discover-list');
    var scanBtn = document.getElementById('$idPrefix-scan-btn');
    function runScan() {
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
    runScan();
    ''' : ''}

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
