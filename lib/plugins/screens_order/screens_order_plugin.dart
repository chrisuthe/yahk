import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/screen_navigator.dart';
import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../modules/module_registry.dart';
import '../../modules/yahk_module.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// Screens & Order plugin — first device-category plugin.
///
/// Owns module placement (where each module appears: Swipe row, Top Menu
/// (`menu1`), Bottom Menu (`menu2`)) and the Swipe row reorder list.
///
/// Status: always [PluginConfigStatus.configured] — every module ships with
/// a sane default placement, so there's nothing the user must fill in.
class ScreensOrderPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.screens_order';

  @override
  String get name => 'Screens & Order';

  @override
  IconData get icon => Icons.swap_horiz;

  @override
  PluginCategory get category => PluginCategory.device;

  @override
  int get order => 10;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return const _ScreensOrderPanel();
  }

  // Web settings: live swipe-row preview, module placement pills (Swipe /
  // Top Menu / Bottom Menu), and swipe-row ordering. Each of the three fields
  // persists through `yahk.save` (the generic typed /api/config writer). The
  // hidden `data-config-path` markers satisfy the web parity drift-guard.
  @override
  String buildSettingsHtml(WebContext ctx) {
    final modules = modulesForConfig(ctx.config);
    final data = <String, dynamic>{
      'modules': modules
          .map((m) => {
                'id': m.id,
                'name': m.name,
                'defaultOrder': m.defaultOrder,
                'community': m.isCommunity,
              })
          .toList(),
      'enabledModules': ctx.config.enabledModules,
      'modulePlacements': ctx.config.modulePlacements,
      'moduleOrder': ctx.config.moduleOrder,
    };
    // Escape `<` so a webview title can't break out of the <script> block;
    // `<` is a valid JSON/JS escape that decodes back to `<`.
    final dataJson = jsonEncode(data).replaceAll('<', '\\u003c');
    return _screensOrderHtml.replaceFirst('/*__DATA__*/', dataJson);
  }
}

/// Self-contained HTML + JS for the web Screens & Order panel (AMOLED theme).
const _screensOrderHtml = r'''
<style>
  #screens-order-panel .so-preview-card {
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 14px; padding: 14px 16px; margin-bottom: 18px;
  }
  #screens-order-panel .so-preview-title {
    font-size: 11px; font-weight: 700; letter-spacing: 0.08em;
    text-transform: uppercase; color: var(--mute, #94a3b8); margin-bottom: 10px;
  }
  #screens-order-panel .so-strip {
    display: flex; flex-wrap: wrap; align-items: center; gap: 6px;
  }
  #screens-order-panel .so-pill {
    display: inline-flex; align-items: center; gap: 5px;
    padding: 5px 11px; border-radius: 999px; font-size: 12.5px; font-weight: 500;
    background: var(--card, #13161f); border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    color: var(--ink, #f8fafc);
  }
  #screens-order-panel .so-pill.home {
    background: rgba(251, 191, 36, 0.16);
    border-color: rgba(251, 191, 36, 0.45);
    color: var(--amber, #fbbf24); font-weight: 700;
  }
  #screens-order-panel .so-pill.fixed {
    color: var(--mute, #94a3b8); border-style: dashed;
  }
  #screens-order-panel .so-arrow { color: #475569; font-size: 12px; }
  #screens-order-panel .so-row {
    display: flex; align-items: center; gap: 12px; flex-wrap: wrap;
    padding: 12px 14px; margin-bottom: 8px;
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule, rgba(255,255,255,0.08));
    border-radius: 12px;
  }
  #screens-order-panel .so-row.home-row {
    border-color: rgba(251, 191, 36, 0.38);
    background: rgba(251, 191, 36, 0.08);
  }
  #screens-order-panel .so-row.home-row .so-name {
    color: var(--amber, #fbbf24);
  }
  #screens-order-panel .so-home-badge {
    font-size: 12px; color: var(--mute, #94a3b8); flex: 1;
  }
  #screens-order-panel .so-name {
    min-width: 145px; font-size: 14px; font-weight: 600; color: var(--ink, #f8fafc);
  }
  #screens-order-panel .so-chips { display: flex; flex-wrap: wrap; gap: 6px; flex: 1; }
  #screens-order-panel .so-chip {
    display: inline-flex; align-items: center; gap: 6px;
    padding: 6px 11px; background: var(--card, #13161f);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 999px; font-size: 12.5px; color: var(--mute, #94a3b8); cursor: pointer;
    transition: border-color 140ms ease, background 140ms ease, color 140ms ease;
  }
  #screens-order-panel .so-chip.on {
    background: rgba(245, 158, 11, 0.14);
    border-color: rgba(251, 191, 36, 0.4);
    color: var(--amber, #fbbf24); font-weight: 600;
  }
  #screens-order-panel .so-chip input { display: none; }
  #screens-order-panel .so-reorder { display: flex; gap: 4px; }
  #screens-order-panel .so-btn {
    width: 30px; height: 30px; background: var(--card, #13161f);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.14));
    border-radius: 8px; color: var(--ink, #f8fafc); font-size: 14px; cursor: pointer;
  }
  #screens-order-panel .so-btn:disabled { opacity: 0.25; cursor: default; }
  #screens-order-panel .so-footer { padding-top: 8px; }
  #screens-order-panel .so-reset {
    background: none; border: none; color: var(--mute, #94a3b8); font-size: 13px;
    cursor: pointer; padding: 4px 0; text-decoration: underline;
  }
</style>
<div class="field">
  <label>Screens &amp; Order</label>
  <div class="hint" style="color:var(--mute,#94a3b8);font-size:12.5px;padding:0 0 12px">
    Choose where each screen appears (Swipe row, Top Menu, or Bottom Menu) and reorder your swipe screens. Changes save automatically.
  </div>
  <div id="screens-order-panel">Loading screens…</div>
  <input type="hidden" data-config-path="enabledModules" data-no-auto-save>
  <input type="hidden" data-config-path="modulePlacements" data-no-auto-save>
  <input type="hidden" data-config-path="moduleOrder" data-no-auto-save>
</div>
<script>
(function () {
  var DATA = /*__DATA__*/;
  var root = document.getElementById('screens-order-panel');
  if (!root) return;

  var modules = DATA.modules || [];
  var enabled = (DATA.enabledModules || []).slice();
  var placements = {};
  var src = DATA.modulePlacements || {};
  for (var k in src) {
    if (Object.prototype.hasOwnProperty.call(src, k)) {
      placements[k] = (src[k] || []).slice();
    }
  }
  var order = (DATA.moduleOrder || []).slice();

  var PLACEMENTS = [
    { id: 'swipe', label: 'Swipe' },
    { id: 'menu1', label: 'Top Menu' },
    { id: 'menu2', label: 'Bottom Menu' }
  ];

  function byId(id) {
    for (var i = 0; i < modules.length; i++) {
      if (modules[i].id === id) return modules[i];
    }
    return null;
  }

  // Full display order including 'home' so Home can be positioned freely.
  function displayOrder() {
    var seen = {};
    var result = [];
    var hasHome = order.indexOf('home') !== -1;
    if (order.length) {
      if (!hasHome) { seen['home'] = true; result.push('home'); }
      order.forEach(function (id) {
        if ((id === 'home' || byId(id)) && !seen[id]) {
          seen[id] = true; result.push(id);
        }
      });
    }
    var rest = modules.filter(function (m) { return !seen[m.id]; });
    rest.sort(function (a, b) { return a.defaultOrder - b.defaultOrder; });
    if (!seen['home']) {
      rest.forEach(function (m) {
        if (m.defaultOrder < 0) result.push(m.id);
      });
      result.push('home');
      rest.forEach(function (m) {
        if (m.defaultOrder >= 0) result.push(m.id);
      });
    } else {
      rest.forEach(function (m) { result.push(m.id); });
    }
    return result;
  }

  function savePlacements() {
    var out = {};
    for (var id in placements) {
      if (placements[id] && placements[id].length) out[id] = placements[id];
    }
    yahk.save('modulePlacements', out);
  }
  function saveOrder() { yahk.save('moduleOrder', order); }

  function move(id, delta) {
    var ids = displayOrder();
    var i = ids.indexOf(id);
    var j = i + delta;
    if (i === -1 || j < 0 || j >= ids.length) return;
    var tmp = ids[i]; ids[i] = ids[j]; ids[j] = tmp;
    order = ids;
    saveOrder();
    render();
  }

  function renderPreview(ids) {
    var card = document.createElement('div');
    card.className = 'so-preview-card';
    var title = document.createElement('div');
    title.className = 'so-preview-title';
    title.textContent = 'Swipe Row Preview';
    card.appendChild(title);

    var strip = document.createElement('div');
    strip.className = 'so-strip';
    var items = [];
    ids.forEach(function (id) {
      if (id === 'home') {
        items.push({ label: 'Home', cls: 'home' });
      } else {
        var m = byId(id);
        if (m && (placements[m.id] || []).indexOf('swipe') !== -1) {
          items.push({ label: m.name, cls: '' });
        }
      }
    });
    items.push({ label: 'Settings', cls: 'fixed' });

    items.forEach(function (it, idx) {
      if (idx > 0) {
        var arrow = document.createElement('span');
        arrow.className = 'so-arrow';
        arrow.textContent = '›';
        strip.appendChild(arrow);
      }
      var pill = document.createElement('span');
      pill.className = 'so-pill' + (it.cls ? ' ' + it.cls : '');
      pill.textContent = it.label;
      strip.appendChild(pill);
    });
    card.appendChild(strip);
    return card;
  }

  function render() {
    root.textContent = '';
    var ids = displayOrder();
    root.appendChild(renderPreview(ids));

    ids.forEach(function (id, idx) {
      if (id === 'home') {
        var hrow = document.createElement('div');
        hrow.className = 'so-row home-row';
        var hname = document.createElement('div');
        hname.className = 'so-name';
        hname.textContent = 'Home';
        hrow.appendChild(hname);
        var hbadge = document.createElement('div');
        hbadge.className = 'so-home-badge';
        hbadge.textContent = 'Always in Swipe row — move up/down to set screens left & right of Home';
        hrow.appendChild(hbadge);
        var hreorder = document.createElement('div');
        hreorder.className = 'so-reorder';
        var hup = document.createElement('button');
        hup.type = 'button';
        hup.className = 'so-btn';
        hup.textContent = '↑';
        hup.disabled = idx === 0;
        hup.addEventListener('click', function () { move('home', -1); });
        var hdown = document.createElement('button');
        hdown.type = 'button';
        hdown.className = 'so-btn';
        hdown.textContent = '↓';
        hdown.disabled = idx === ids.length - 1;
        hdown.addEventListener('click', function () { move('home', 1); });
        hreorder.appendChild(hup);
        hreorder.appendChild(hdown);
        hrow.appendChild(hreorder);
        root.appendChild(hrow);
        return;
      }
      var m = byId(id);
      if (!m) return;
      var row = document.createElement('div');
      row.className = 'so-row';

      var name = document.createElement('div');
      name.className = 'so-name';
      name.textContent = m.name;
      row.appendChild(name);

      var chips = document.createElement('div');
      chips.className = 'so-chips';
      PLACEMENTS.forEach(function (p) {
        var list = placements[id] || [];
        var isOn = list.indexOf(p.id) !== -1;
        var chip = document.createElement('label');
        chip.className = 'so-chip' + (isOn ? ' on' : '');
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = isOn;
        cb.addEventListener('change', function () {
          var l = placements[id] || (placements[id] = []);
          var i = l.indexOf(p.id);
          if (cb.checked) { if (i === -1) l.push(p.id); }
          else if (i !== -1) l.splice(i, 1);
          savePlacements();
          render();
        });
        var span = document.createElement('span');
        span.textContent = (isOn ? '✓ ' : '') + p.label;
        chip.appendChild(cb);
        chip.appendChild(span);
        chips.appendChild(chip);
      });
      row.appendChild(chips);

      var reorder = document.createElement('div');
      reorder.className = 'so-reorder';
      var up = document.createElement('button');
      up.type = 'button';
      up.className = 'so-btn';
      up.textContent = '↑';
      up.disabled = idx === 0;
      up.addEventListener('click', function () { move(id, -1); });
      var down = document.createElement('button');
      down.type = 'button';
      down.className = 'so-btn';
      down.textContent = '↓';
      down.disabled = idx === ids.length - 1;
      down.addEventListener('click', function () { move(id, 1); });
      reorder.appendChild(up);
      reorder.appendChild(down);
      row.appendChild(reorder);

      root.appendChild(row);
    });

    if (order.length) {
      var footer = document.createElement('div');
      footer.className = 'so-footer';
      var reset = document.createElement('button');
      reset.type = 'button';
      reset.className = 'so-reset';
      reset.textContent = 'Reset order to default';
      reset.addEventListener('click', function () {
        order = [];
        saveOrder();
        render();
      });
      footer.appendChild(reset);
      root.appendChild(footer);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', render);
  } else {
    render();
  }
})();
</script>
''';

class _ScreensOrderPanel extends ConsumerWidget {
  const _ScreensOrderPanel();

  void _togglePlacement(
    WidgetRef ref,
    HubConfig config,
    String moduleId,
    String placement,
  ) {
    final updated = Map<String, List<String>>.from(config.modulePlacements);
    final list = List<String>.from(updated[moduleId] ?? const []);
    if (list.contains(placement)) {
      list.remove(placement);
    } else {
      list.add(placement);
    }
    if (list.isEmpty) {
      updated.remove(moduleId);
    } else {
      updated[moduleId] = list;
    }
    ref.read(hubConfigProvider.notifier).update(
          (c) => c.copyWith(modulePlacements: updated),
        );
  }

  void _moveSwipeEntry(
    WidgetRef ref,
    List<String> swipeOrderIds,
    int oldIndex,
    int newIndex,
  ) {
    if (newIndex < 0 ||
        newIndex >= swipeOrderIds.length ||
        oldIndex == newIndex) {
      return;
    }
    final ids = List<String>.from(swipeOrderIds);
    final item = ids.removeAt(oldIndex);
    ids.insert(newIndex, item);
    ref.read(hubConfigProvider.notifier).update(
          (c) => c.copyWith(moduleOrder: ids),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final config = ref.watch(hubConfigProvider);
    final allModules = ref.watch(allModulesProvider);
    final layout = ref.watch(shellLayoutProvider);
    final coreModules = allModules.where((m) => !m.isCommunity).toList();
    final communityModules = allModules.where((m) => m.isCommunity).toList();

    // Ordered Swipe row entries including 'home' so Home can be freely
    // positioned anywhere among the Swipe screens.
    final swipeEntries = <({String id, YahkModule? module})>[
      for (final m in layout.left) (id: m.id, module: m),
      (id: 'home', module: null),
      for (final m in layout.right) (id: m.id, module: m),
    ];
    final swipeOrderIds = swipeEntries.map((e) => e.id).toList();
    final homePos = swipeOrderIds.indexOf('home');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Live Swipe Strip Preview
        _SwipePreviewCard(layout: layout),
        const SizedBox(height: YahkSpacing.x5),

        // 2. Swipe Row Order (includes Home so you can position it freely!)
        Row(
          children: [
            Expanded(
              child: Text(
                'SWIPE ROW ORDER',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: c.textMuted,
                ),
              ),
            ),
            if (config.moduleOrder.isNotEmpty)
              TextButton(
                onPressed: () {
                  ref.read(hubConfigProvider.notifier).update(
                        (cfg) => cfg.copyWith(moduleOrder: const []),
                      );
                },
                child: Text(
                  'Reset order',
                  style: TextStyle(fontSize: 12.5, color: c.accentText),
                ),
              ),
          ],
        ),
        const SizedBox(height: YahkSpacing.x2),
        Container(
          decoration: BoxDecoration(
            color: c.raised,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.inkAt(0.08)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < swipeEntries.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.inkAt(0.06)),
                if (swipeEntries[i].id == 'home')
                  _HomeOrderRow(
                    onMoveUp: i > 0
                        ? () => _moveSwipeEntry(ref, swipeOrderIds, i, i - 1)
                        : null,
                    onMoveDown: i < swipeEntries.length - 1
                        ? () => _moveSwipeEntry(ref, swipeOrderIds, i, i + 1)
                        : null,
                  )
                else
                  _SwipeOrderRow(
                    module: swipeEntries[i].module!,
                    sideLabel: i < homePos ? 'Left of Home' : 'Right of Home',
                    onMoveUp: i > 0
                        ? () => _moveSwipeEntry(ref, swipeOrderIds, i, i - 1)
                        : null,
                    onMoveDown: i < swipeEntries.length - 1
                        ? () => _moveSwipeEntry(ref, swipeOrderIds, i, i + 1)
                        : null,
                    onRemove: () => _togglePlacement(
                      ref,
                      config,
                      swipeEntries[i].id,
                      'swipe',
                    ),
                  ),
              ],
            ],
          ),
        ),

        const SizedBox(height: YahkSpacing.x6),

        // 3. All Screens & Placements
        Text(
          'ALL SCREENS',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Tap where each screen should appear: horizontal Swipe row, Top Menu, or Bottom Menu.',
          style: TextStyle(fontSize: 12.5, color: c.textMuted),
        ),
        const SizedBox(height: YahkSpacing.x3),
        for (final m in coreModules) ...[
          _ModuleCard(
            module: m,
            placements: config.modulePlacements[m.id] ?? const [],
            onToggle: (p) => _togglePlacement(ref, config, m.id, p),
          ),
          const SizedBox(height: YahkSpacing.x2),
        ],

        if (communityModules.isNotEmpty) ...[
          const SizedBox(height: YahkSpacing.x4),
          Text(
            'COMMUNITY CONTRIBUTED',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color: c.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Modules contributed by the community. Disabled by default — enable at your own discretion.',
            style: TextStyle(fontSize: 12.5, color: c.textMuted),
          ),
          const SizedBox(height: YahkSpacing.x2),
          for (final m in communityModules) ...[
            _ModuleCard(
              module: m,
              placements: config.modulePlacements[m.id] ?? const [],
              onToggle: (p) => _togglePlacement(ref, config, m.id, p),
            ),
            const SizedBox(height: YahkSpacing.x2),
          ],
        ],
      ],
    );
  }
}

class _SwipePreviewCard extends StatelessWidget {
  final ShellLayout layout;
  const _SwipePreviewCard({required this.layout});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(YahkSpacing.x4),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.swap_horiz, size: 16, color: c.accentText),
              const SizedBox(width: 6),
              Text(
                'SWIPE ROW PREVIEW',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: c.accentText,
                ),
              ),
            ],
          ),
          const SizedBox(height: YahkSpacing.x3),
          Wrap(
            spacing: 6,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < layout.screens.length; i++) ...[
                if (i > 0)
                  Icon(Icons.chevron_right, size: 16, color: c.inkAt(0.3)),
                _previewPill(layout.screens[i], c),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _previewPill(ShellScreen screen, YahkColors c) {
    final isHome = screen.id == 'home';
    final isSettings = screen.id == 'settings';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: isHome ? c.accentFill : c.inkAt(0.06),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isHome
              ? c.accent
              : (isSettings ? c.inkAt(0.22) : c.inkAt(0.12)),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isHome) ...[
            Icon(Icons.home, size: 13, color: c.onAccent),
            const SizedBox(width: 4),
          ] else if (isSettings) ...[
            Icon(Icons.settings, size: 13, color: c.textMuted),
            const SizedBox(width: 4),
          ],
          Text(
            screen.name,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isHome ? FontWeight.w700 : FontWeight.w500,
              color: isHome
                  ? c.onAccent
                  : (isSettings ? c.textMuted : c.text),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeOrderRow extends StatelessWidget {
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const _HomeOrderRow({
    required this.onMoveUp,
    required this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x3,
        vertical: YahkSpacing.x2,
      ),
      color: c.accent.withValues(alpha: 0.08),
      child: Row(
        children: [
          Icon(Icons.home, size: 20, color: c.accentText),
          const SizedBox(width: YahkSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Home',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: c.accentText,
                  ),
                ),
                Text(
                  'Start screen (always in Swipe row)',
                  style: TextStyle(fontSize: 11.5, color: c.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onMoveUp,
            icon: Icon(
              Icons.arrow_upward,
              size: 18,
              color: onMoveUp != null ? c.accentText : c.inkAt(0.18),
            ),
            tooltip: 'Move earlier',
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: onMoveDown,
            icon: Icon(
              Icons.arrow_downward,
              size: 18,
              color: onMoveDown != null ? c.accentText : c.inkAt(0.18),
            ),
            tooltip: 'Move later',
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 34),
        ],
      ),
    );
  }
}

class _SwipeOrderRow extends StatelessWidget {
  final YahkModule module;
  final String sideLabel;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;

  const _SwipeOrderRow({
    required this.module,
    required this.sideLabel,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x3,
        vertical: YahkSpacing.x2,
      ),
      child: Row(
        children: [
          Icon(module.icon, size: 20, color: c.accentText),
          const SizedBox(width: YahkSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  module.name,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: c.text,
                  ),
                ),
                Text(
                  sideLabel,
                  style: TextStyle(fontSize: 11.5, color: c.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onMoveUp,
            icon: Icon(
              Icons.arrow_upward,
              size: 18,
              color: onMoveUp != null ? c.textSecondary : c.inkAt(0.18),
            ),
            tooltip: 'Move earlier',
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: onMoveDown,
            icon: Icon(
              Icons.arrow_downward,
              size: 18,
              color: onMoveDown != null ? c.textSecondary : c.inkAt(0.18),
            ),
            tooltip: 'Move later',
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            onPressed: onRemove,
            icon: Icon(Icons.close, size: 18, color: c.textMuted),
            tooltip: 'Remove from Swipe row',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final YahkModule module;
  final List<String> placements;
  final ValueChanged<String> onToggle;

  const _ModuleCard({
    required this.module,
    required this.placements,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final active = placements.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x3,
        vertical: YahkSpacing.x3,
      ),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active ? c.inkAt(0.14) : c.inkAt(0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                module.icon,
                size: 20,
                color: active ? c.accentText : c.textMuted,
              ),
              const SizedBox(width: YahkSpacing.x3),
              Expanded(
                child: Text(
                  module.name,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: active ? c.text : c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: YahkSpacing.x2),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _placementPill(
                label: 'Swipe',
                icon: Icons.swap_horiz,
                selected: placements.contains('swipe'),
                onTap: () => onToggle('swipe'),
                c: c,
              ),
              _placementPill(
                label: 'Top Menu',
                icon: Icons.keyboard_arrow_down,
                selected: placements.contains('menu1'),
                onTap: () => onToggle('menu1'),
                c: c,
              ),
              _placementPill(
                label: 'Bottom Menu',
                icon: Icons.tune,
                selected: placements.contains('menu2'),
                onTap: () => onToggle('menu2'),
                c: c,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _placementPill({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    required YahkColors c,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? c.accentFill : c.inkAt(0.05),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? c.accent : c.inkAt(0.1),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check : icon,
              size: 14,
              color: selected ? c.onAccent : c.textMuted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.onAccent : c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
