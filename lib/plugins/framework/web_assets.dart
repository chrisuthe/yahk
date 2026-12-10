// Inline frontend assets served by the web portal. Kept as Dart constants
// to match the existing pattern (raw HTML strings) — no separate static
// file serving needed.

/// The YAHK mark as the portal's favicon, inlined so it needs no route.
/// Generated from branding/yahk-favicon.svg (Concept C Y-horn monogram).
const yahkFaviconLink =
    r'''<link rel="icon" type="image/svg+xml" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 64'%3E%3Cdefs%3E%3ClinearGradient id='g' x1='32' y1='4' x2='32' y2='60' gradientUnits='userSpaceOnUse'%3E%3Cstop offset='0%25' stop-color='%23FBBF24'/%3E%3Cstop offset='55%25' stop-color='%23F59E0B'/%3E%3Cstop offset='100%25' stop-color='%23F97316'/%3E%3C/linearGradient%3E%3C/defs%3E%3Crect width='64' height='64' rx='15' fill='%2309090B'/%3E%3Crect x='4.5' y='4.5' width='55' height='55' rx='12' fill='none' stroke='url(%23g)' stroke-width='4'/%3E%3Cpath d='M15.5 15.5H24v4c0 5 5 7 8 10.5 3-3.5 8-5.5 8-10.5v-4h8.5v4c0 9-11.5 10.5-11.5 18V49H27V37.5c0-7.5-11.5-9-11.5-18Z' fill='url(%23g)'/%3E%3C/svg%3E">''';

/// Inline Concept C Y-horn SVG mark for portal headers and the unlock card.
const yahkMarkSvg =
    r'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" aria-hidden="true"><defs><linearGradient id="yahk-g" x1="256" y1="48" x2="256" y2="464" gradientUnits="userSpaceOnUse"><stop offset="0%" stop-color="#FBBF24"/><stop offset="55%" stop-color="#F59E0B"/><stop offset="100%" stop-color="#F97316"/></linearGradient></defs><rect x="48" y="48" width="416" height="416" rx="88" fill="none" stroke="url(#yahk-g)" stroke-width="28"/><path d="M 136 134 L 196 134 L 196 160 C 196 200 234 214 256 240 C 278 214 316 200 316 160 L 316 134 L 376 134 L 376 162 C 376 228 288 238 288 294 L 288 382 L 224 382 L 224 294 C 224 238 136 228 136 162 Z" fill="none" stroke="url(#yahk-g)" stroke-width="28" stroke-linejoin="round" stroke-linecap="round"/></svg>''';

/// Returns [yahkMarkSvg] with a unique `<linearGradient>` ID so multiple
/// instances in the same HTML document (e.g. a `display:none` mobile bar and
/// a visible desktop sidebar) never collide on `#yahk-g`.
String yahkMarkSvgWithId(String gradId) =>
    yahkMarkSvg.replaceAll('yahk-g', gradId);

/// CSS served alongside plugin panels in the web portal (AMOLED YAHK theme).
const yahkCss = r'''
:root {
  --bg: #09090b;
  --surface: #0e1016;
  --card: #13161f;
  --ink: #f8fafc;
  --mute: #94a3b8;
  --rule: rgba(255, 255, 255, 0.08);
  --rule-strong: rgba(255, 255, 255, 0.14);
  --amber: #fbbf24;
  --ember: #f59e0b;
  --coral: #f97316;
  --brand-grad: linear-gradient(135deg, #fbbf24 0%, #f59e0b 55%, #f97316 100%);
  --sky: #38bdf8;
}

* { box-sizing: border-box; margin: 0; padding: 0; }

/* Self-hosted Material Icons font, served by LocalApiServer from the bundled
   Flutter asset so glyphs render with no internet access and match the
   on-device sidebar (including outlined variants). */
@font-face {
  font-family: 'MaterialIcons';
  font-style: normal;
  font-weight: 400;
  src: url('/assets/material-icons.otf') format('opentype');
}
.row-icon, .panel-icon {
  font-family: 'MaterialIcons';
  font-weight: normal;
  font-style: normal;
  line-height: 1;
  flex-shrink: 0;
  -webkit-font-smoothing: antialiased;
  text-rendering: optimizeLegibility;
}
.row-icon { font-size: 18px; }
.panel-icon { font-size: 22px; color: var(--amber); }

body {
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  background: var(--bg);
  color: var(--ink);
  min-height: 100vh;
  display: flex;
  accent-color: var(--ember);
}

a { color: var(--amber); }

/* Mobile top bar (hidden on desktop) */
.mobile-bar {
  display: none;
  align-items: center;
  gap: 12px;
  padding: 12px 16px;
  background: rgba(9, 9, 11, 0.9);
  backdrop-filter: blur(14px);
  border-bottom: 1px solid var(--rule);
  position: sticky;
  top: 0;
  z-index: 90;
}
.menu-btn {
  background: var(--card);
  border: 1px solid var(--rule-strong);
  color: var(--ink);
  border-radius: 8px;
  width: 38px;
  height: 38px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  font-size: 18px;
  cursor: pointer;
}
.mobile-brand {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-weight: 700;
  letter-spacing: 0.08em;
  color: var(--ink);
  text-decoration: none;
}
.mobile-brand svg { width: 24px; height: 24px; }

/* Sidebar */
.sidebar {
  width: 260px;
  background: var(--surface);
  border-right: 1px solid var(--rule);
  padding: 16px 10px 24px;
  overflow-y: auto;
  flex-shrink: 0;
}
.brand-header {
  display: flex;
  align-items: center;
  gap: 11px;
  padding: 4px 10px 16px;
  margin-bottom: 8px;
  border-bottom: 1px solid var(--rule);
  text-decoration: none;
  color: var(--ink);
}
.brand-header svg { width: 32px; height: 32px; flex-shrink: 0; }
.brand-title {
  font-size: 17px;
  font-weight: 800;
  letter-spacing: 0.1em;
  line-height: 1.1;
  color: #fff;
}
.brand-sub {
  font-size: 10.5px;
  color: var(--mute);
  margin-top: 2px;
}
.sidebar .category {
  font-size: 10.5px;
  color: #64748b;
  text-transform: uppercase;
  letter-spacing: 0.1em;
  font-weight: 700;
  padding: 14px 12px 6px;
}
.sidebar .row {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 9px 12px;
  margin: 2px 0;
  border-radius: 10px;
  color: #cbd5e1;
  text-decoration: none;
  font-size: 13.5px;
  font-weight: 500;
  cursor: pointer;
  border: 1px solid transparent;
  transition: background 140ms ease, color 140ms ease, border-color 140ms ease;
}
.sidebar .row.selected {
  background: rgba(245, 158, 11, 0.13);
  border-color: rgba(251, 191, 36, 0.28);
  color: var(--amber);
  font-weight: 600;
}
.sidebar .row:hover:not(.selected) {
  background: rgba(255, 255, 255, 0.04);
  color: #fff;
}
.sidebar .row.legacy {
  color: rgba(203, 213, 225, 0.6);
  font-style: italic;
}
.sidebar .community-tag {
  font-size: 9px;
  color: var(--mute);
  background: rgba(255, 255, 255, 0.06);
  padding: 2px 6px;
  border-radius: 999px;
  margin-left: auto;
}
.sidebar .ha-dep-tag {
  font-size: 9.5px;
  font-weight: 700;
  letter-spacing: 0.04em;
  color: var(--amber);
  background: rgba(251, 191, 36, 0.12);
  border: 1px solid rgba(251, 191, 36, 0.28);
  padding: 1px 6px;
  border-radius: 999px;
  margin-left: auto;
}
.ha-prereq-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 14px;
  flex-wrap: wrap;
  padding: 13px 16px;
  border-radius: 12px;
  margin-bottom: 20px;
  font-size: 13.5px;
  line-height: 1.45;
}
.ha-prereq-banner.required {
  background: rgba(251, 191, 36, 0.10);
  border: 1px solid rgba(251, 191, 36, 0.32);
  color: #fde68a;
}
.ha-prereq-banner.partial {
  background: rgba(56, 189, 248, 0.09);
  border: 1px solid rgba(56, 189, 248, 0.28);
  color: #bae6fd;
}
.ha-prereq-cta {
  display: inline-flex;
  align-items: center;
  padding: 7px 14px;
  border-radius: 999px;
  background: var(--brand-grad);
  color: #09090b !important;
  font-weight: 700;
  font-size: 12.5px;
  text-decoration: none;
  white-space: nowrap;
}
.ha-prereq-cta:hover { filter: brightness(1.06); }

/* Main panel */
.panel {
  flex: 1;
  padding: 28px 32px;
  overflow-y: auto;
  max-width: 960px;
}
.panel-header {
  display: flex;
  align-items: center;
  gap: 14px;
  padding-bottom: 18px;
  margin-bottom: 24px;
  border-bottom: 1px solid var(--rule);
}
.panel-icon-badge {
  width: 40px;
  height: 40px;
  border-radius: 11px;
  background: rgba(245, 158, 11, 0.12);
  border: 1px solid rgba(251, 191, 36, 0.25);
  display: inline-flex;
  align-items: center;
  justify-content: center;
  flex-shrink: 0;
}
.panel-header h1 {
  font-size: 24px;
  font-weight: 600;
  letter-spacing: -0.02em;
  color: #fff;
}

/* Fields */
.field { margin-bottom: 18px; }
.field label {
  display: block;
  font-size: 13px;
  font-weight: 500;
  color: var(--mute);
  margin-bottom: 6px;
}
.field input[type="text"],
.field input[type="password"],
.field input[type="number"],
.field select,
.field textarea {
  width: 100%;
  padding: 10px 13px;
  background: var(--card);
  border: 1px solid var(--rule-strong);
  border-radius: 10px;
  color: var(--ink);
  font-size: 14px;
  outline: none;
  transition: border-color 140ms ease, box-shadow 140ms ease;
}
.field input:focus,
.field select:focus,
.field textarea:focus {
  border-color: var(--amber);
  box-shadow: 0 0 0 3px rgba(251, 191, 36, 0.16);
}
button {
  font-family: inherit;
}

/* Backdrop for mobile drawer */
.sidebar-backdrop {
  display: none;
  position: fixed;
  inset: 0;
  background: rgba(0, 0, 0, 0.65);
  z-index: 95;
}
.sidebar-backdrop.open { display: block; }

/* Responsive */
@media (max-width: 900px) {
  body { flex-direction: column; }
  .mobile-bar { display: flex; }
  .sidebar {
    position: fixed;
    top: 0;
    left: -270px;
    height: 100vh;
    z-index: 100;
    transition: left 0.2s ease;
  }
  .sidebar.open { left: 0; }
  .panel { padding: 18px 16px; max-width: none; }
}
''';

/// Inline JS helpers. Plugins emit `yahk.field(...)` calls that bind
/// auto-save behavior. Plugins emit `yahk.action(...)` to call their
/// backend routes.
const yahkJs = r'''
window.yahk = (function () {
  // Bearer token injected by the server at render time.
  const BEARER = window.__YAHK_BEARER__;
  const PLUGIN_PREFIX = window.__YAHK_PLUGIN_PREFIX__ || '';
  let debounceTimers = {};

  function field(configPath, opts) {
    opts = opts || {};
    const debounceMs = opts.debounce != null ? opts.debounce : 300;
    document.querySelectorAll('input[data-config-path="' + configPath + '"], select[data-config-path="' + configPath + '"]').forEach(el => {
      const isCheckbox = el.tagName === 'INPUT' && el.type === 'checkbox';
      const isSelect = el.tagName === 'SELECT';
      const event = (isCheckbox || isSelect) ? 'change' : 'input';
      el.addEventListener(event, () => {
        clearTimeout(debounceTimers[configPath]);
        debounceTimers[configPath] = setTimeout(() => {
          const value = isCheckbox ? el.checked : el.value;
          save(configPath, value);
        }, debounceMs);
      });
    });
  }

  async function save(configPath, value) {
    const body = {};
    body[configPath] = value;
    const res = await fetch('/api/config', {
      method: 'POST',
      headers: {
        'Authorization': 'Bearer ' + BEARER,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
    });
    if (!res.ok) console.error('save failed', configPath, res.status);
  }

  async function action(path, body) {
    const res = await fetch(PLUGIN_PREFIX + '/' + path, {
      method: body ? 'POST' : 'GET',
      headers: {
        'Authorization': 'Bearer ' + BEARER,
        'Content-Type': 'application/json',
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    if (!res.ok) throw new Error('Action failed: ' + res.status);
    return res.json();
  }

  // Auto-bind all fields with [data-config-path] on page load. Plugins
  // can opt out by adding [data-no-auto-save].
  function autoBindFields() {
    document.querySelectorAll('input[data-config-path]:not([data-no-auto-save]), select[data-config-path]:not([data-no-auto-save])')
      .forEach(el => field(el.dataset.configPath));
  }

  function bindMobileMenu() {
    const btn = document.getElementById('menuToggle');
    const sidebar = document.querySelector('.sidebar');
    const backdrop = document.getElementById('sidebarBackdrop');
    if (!btn || !sidebar) return;
    function close() {
      sidebar.classList.remove('open');
      if (backdrop) backdrop.classList.remove('open');
    }
    btn.addEventListener('click', () => {
      const open = sidebar.classList.toggle('open');
      if (backdrop) backdrop.classList.toggle('open', open);
    });
    if (backdrop) backdrop.addEventListener('click', close);
  }

  document.addEventListener('DOMContentLoaded', () => {
    autoBindFields();
    bindMobileMenu();
  });

  return { field, action, save };
})();
''';
