import '../web_context.dart';

/// Path of the shared Home Assistant entity-list route (see
/// [HomeAssistantPlugin.registerHttpRoutes]). It is owned by the HA plugin but
/// reached from any panel — the night-mode picker lives on the Display panel,
/// whose own plugin prefix can't see this route, so the field fetches the
/// absolute path with the page-global bearer token rather than the
/// prefix-scoped `yahk.action` helper.
const _haEntitiesRoute = '/api/plugin/yahk.ha/entities';

/// Web-only searchable single-select picker for a Home Assistant entity id,
/// bound to a string [configPath] on HubConfig.
///
/// Renders a real `<input data-config-path>` (the canonical value: free-text
/// fallback when HA is unreachable, auto-saved by the generic field binder,
/// and the `web_parity_guard_test` ledger marker) with a searchable list of
/// live HA entities layered on top. Clicking a row fills the input and fires
/// its `input` event so the existing auto-save path persists the pick.
///
/// On-device these fields keep their native pickers (a dynamic `SelectSettingField`
/// for the voice satellite, a bespoke dialog tile for night mode); this class
/// only closes the *web* parity gap, so it intentionally renders HTML only and
/// is not a [SettingField] subclass.
class HaEntityPickerField {
  /// HubConfig field this picker reads/writes (e.g. `voiceAssistantEntityId`).
  /// Null for a picker inside a form, which is not auto-saved: the form reads
  /// the value from the input `haep-<formId>-input`.
  final String? configPath;

  /// Names the form picker's elements when [configPath] is null.
  final String? formId;

  /// Label shown above the field.
  final String label;

  /// Placeholder / hint for the free-text input.
  final String? hint;

  /// Comma-separated HA domains to filter the option list to (e.g.
  /// `assist_satellite`). Null requests the full entity list — used by
  /// night mode, which accepts any entity, mirroring the on-device free-text.
  final String? domains;

  /// When non-null, an empty value represents an automatic mode (e.g.
  /// `"Auto-detect (matches this kiosk automatically)"`). Renders a clean
  /// status badge + "Use Auto-detect" reset button and tucks the manual search
  /// picker inside a collapsible `<details>` (collapsed while in auto mode,
  /// expanded when an explicit entity is set).
  final String? emptyLabel;

  const HaEntityPickerField({
    required String this.configPath,
    required this.label,
    this.hint,
    this.domains,
    this.emptyLabel,
  }) : formId = null;

  const HaEntityPickerField.form({
    required String this.formId,
    required this.label,
    this.hint,
    this.domains,
    this.emptyLabel,
  }) : configPath = null;

  String buildHtml(WebContext ctx) {
    final path = configPath;
    final current =
        path == null ? '' : (ctx.config.toJson()[path] as String?) ?? '';
    final escapedValue = _escapeHtml(current);
    final escapedLabel = _escapeHtml(label);
    final placeholder = hint == null ? '' : 'placeholder="${_escapeHtml(hint!)}"';
    final slug = 'haep-${path ?? formId}';
    final binding = path == null
        ? 'data-no-auto-save'
        : 'data-config-path="$path"';
    final d = domains;
    final url = (d == null || d.isEmpty)
        ? _haEntitiesRoute
        : '$_haEntitiesRoute?domains=${Uri.encodeQueryComponent(d)}';
    final pickerBody = '''
  <input type="text"
         class="yahk-field"
         id="$slug-input"
         $binding
         value="$escapedValue"
         autocomplete="off"
         $placeholder>
  <input type="text"
         id="$slug-search"
         placeholder="Search Home Assistant entities…"
         autocomplete="off"
         style="margin-top:6px">
  <div id="$slug-list" style="margin-top:6px;max-height:220px;overflow-y:auto"></div>
  <div id="$slug-status" style="font-size:11px;color:#666;margin-top:6px"></div>''';

    if (emptyLabel != null) {
      final isAuto = current.isEmpty;
      final escapedEmpty = _escapeHtml(emptyLabel!);
      final modeText = isAuto ? escapedEmpty : escapedValue;
      final dotColor = isAuto ? '#4ade80' : '#fbbf24';
      final openAttr = isAuto ? '' : ' open';
      final resetStyle = isAuto ? 'display:none;' : '';
      return '''
<div class="field">
  <label>$escapedLabel</label>
  <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;padding:10px 13px;background:var(--card,#13161f);border:1px solid var(--rule-strong,rgba(255,255,255,0.14));border-radius:10px">
    <span style="display:inline-flex;align-items:center;gap:8px;font-size:13.5px;color:var(--ink,#f8fafc)">
      <span id="$slug-dot" style="width:8px;height:8px;border-radius:999px;background:$dotColor;flex-shrink:0"></span>
      <span id="$slug-mode">$modeText</span>
    </span>
    <button type="button" id="$slug-reset" style="${resetStyle}padding:5px 10px;border-radius:8px;background:transparent;border:1px solid var(--rule-strong,rgba(255,255,255,0.14));color:var(--mute,#94a3b8);font-size:12px;cursor:pointer">Use Auto-detect</button>
  </div>
  <details style="margin-top:8px"$openAttr>
    <summary style="cursor:pointer;font-size:12.5px;color:var(--mute,#94a3b8);user-select:none">Choose a specific entity manually</summary>
    <div style="margin-top:8px">
$pickerBody
    </div>
  </details>
  <script>${_pickerScript(slug, url, emptyLabel: emptyLabel)}</script>
</div>
''';
    }

    return '''
<div class="field">
  <label>$escapedLabel</label>
$pickerBody
  <script>${_pickerScript(slug, url)}</script>
</div>
''';
  }
}

/// The client-side picker behaviour. Kept free of `\$` and `\\` so it can be a
/// plain interpolated string (only [slug] and [url] are substituted).
String _pickerScript(String slug, String url, {String? emptyLabel}) {
  final escapedEmptyJs =
      (emptyLabel ?? '').replaceAll('\\', '\\\\').replaceAll("'", "\\'");
  return '''
(function () {
  function init() {
    var valueInput = document.getElementById('$slug-input');
    var search = document.getElementById('$slug-search');
    var list = document.getElementById('$slug-list');
    var status = document.getElementById('$slug-status');
    var modeEl = document.getElementById('$slug-mode');
    var dotEl = document.getElementById('$slug-dot');
    var resetBtn = document.getElementById('$slug-reset');
    var emptyLabel = '$escapedEmptyJs';
    if (!valueInput || !list) return;
    var all = [];

    function syncMode() {
      if (!modeEl) return;
      var v = (valueInput.value || '').trim();
      var isAuto = !v;
      modeEl.textContent = isAuto ? emptyLabel : v;
      if (dotEl) dotEl.style.background = isAuto ? '#4ade80' : '#fbbf24';
      if (resetBtn) resetBtn.style.display = isAuto ? 'none' : '';
    }

    if (resetBtn) {
      resetBtn.addEventListener('click', function () {
        valueInput.value = '';
        valueInput.dispatchEvent(new Event('input', { bubbles: true }));
        syncMode();
        render();
      });
    }
    valueInput.addEventListener('input', syncMode);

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
        empty.textContent = all.length ? 'No matches.' : '';
        list.appendChild(empty);
        return;
      }
      shown.slice(0, 200).forEach(function (e) {
        var row = document.createElement('div');
        row.style.cssText = 'padding:8px 10px;background:#161618;border-radius:6px;margin-bottom:4px;cursor:pointer';
        if (e.id === valueInput.value) row.style.background = '#1d2233';
        var nm = document.createElement('div');
        nm.textContent = e.name;
        var id = document.createElement('div');
        id.textContent = e.id;
        id.style.cssText = 'font-size:11px;color:#777';
        row.appendChild(nm);
        row.appendChild(id);
        row.addEventListener('click', function () {
          valueInput.value = e.id;
          valueInput.dispatchEvent(new Event('input', { bubbles: true }));
          status.textContent = 'Selected: ' + e.name;
          syncMode();
          render();
        });
        list.appendChild(row);
      });
    }

    search.addEventListener('input', render);
    status.textContent = 'Loading entities…';
    fetch('$url', {
      headers: { 'Authorization': 'Bearer ' + (window.__YAHK_BEARER__ || '') },
    }).then(function (r) {
      if (!r.ok) throw new Error('http ' + r.status);
      return r.json();
    }).then(function (d) {
      all = d.entities || [];
      status.textContent = all.length
        ? all.length + ' entities — click to select'
        : 'No matching entities in Home Assistant.';
      render();
    }).catch(function () {
      status.textContent = 'Home Assistant unreachable — type the entity ID above.';
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
''';
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
