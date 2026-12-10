import '../../config/hub_config.dart';
import '../plugin_registry.dart' show sortPlugins;
import '../yahk_plugin.dart';
import 'web_assets.dart';
import 'web_context.dart';

/// Renders the full settings page HTML from the plugin registry.
///
/// The selected plugin is passed in; the renderer assembles the sidebar
/// (all plugins grouped by category) and the active plugin's panel (via
/// [YahkPlugin.buildSettingsHtml]).
class WebRenderer {
  /// Plugins to render in the sidebar, in display order.
  final List<YahkPlugin> plugins;

  /// Bearer token to inject so client JS can call /api/* endpoints.
  final String bearerToken;

  /// Current config snapshot, used to hydrate field values when rendering
  /// each plugin's HTML.
  final HubConfig config;

  WebRenderer({
    required this.plugins,
    required this.bearerToken,
    required this.config,
  });

  static const _requiresHaMessages = <String, String>{
    'yahk.weather':
        'Connect Home Assistant first to browse and pick your weather entity.',
    'yahk.lists':
        'Connect Home Assistant first to browse and pick your to-do lists.',
  };

  static const _partialHaMessages = <String, String>{
    'yahk.calendar':
        'Home Assistant isn\u2019t connected yet \u2014 you can still add iCal calendars below, or connect Home Assistant to pick HA calendar entities.',
    'yahk.people':
        'Home Assistant isn\u2019t connected yet \u2014 you can still add local people below, or connect Home Assistant to link HA person entities.',
  };

  /// Render the full page. [selectedId] is the currently-selected plugin
  /// id; if it doesn't match any registered plugin we fall back to the
  /// first plugin in the sorted registry.
  String render({required String selectedId}) {
    final sorted = sortPlugins(plugins);
    final features =
        sorted.where((p) => p.category == PluginCategory.feature).toList();
    final devices =
        sorted.where((p) => p.category == PluginCategory.device).toList();
    final haConnected = config.haUrl.isNotEmpty && config.haToken.isNotEmpty;

    YahkPlugin? selected;
    for (final p in sorted) {
      if (p.id == selectedId) {
        selected = p;
        break;
      }
    }
    selected ??= sorted.isNotEmpty ? sorted.first : null;

    String panelHtml;
    if (selected == null) {
      panelHtml = '<div class="panel-header"><h1>No plugins registered</h1></div>';
    } else {
      final ctx = WebContext(
        config: config,
        apiBearerToken: bearerToken,
        pluginActionPrefix: '/api/plugin/${selected.id}',
      );
      final prereqBanner =
          haConnected ? '' : _renderHaPrereqBanner(selected.id);
      panelHtml = '''
<div class="panel-header">
  <span class="panel-icon-badge">${_iconSpan('panel-icon', selected.icon.codePoint)}</span>
  <h1>${_escape(selected.name)}</h1>
</div>
$prereqBanner${selected.buildSettingsHtml(ctx)}
''';
    }

    final pluginPrefix = selected != null ? '/api/plugin/${selected.id}' : '';
    final activeId = selected?.id ?? '';

    return '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>YAHK Settings</title>
$yahkFaviconLink
<style>$yahkCss</style>
</head>
<body>
<header class="mobile-bar">
  <button id="menuToggle" class="menu-btn" type="button" aria-label="Toggle menu">&#9776;</button>
  <a class="mobile-brand" href="/">${yahkMarkSvgWithId('yahk-g-mobile')}<span>YAHK</span></a>
</header>
<div id="sidebarBackdrop" class="sidebar-backdrop"></div>
<aside class="sidebar">
<a class="brand-header" href="/">
  ${yahkMarkSvgWithId('yahk-g-sidebar')}
  <div>
    <div class="brand-title">YAHK</div>
    <div class="brand-sub">Yet Another Home Kiosk</div>
  </div>
</a>
${_renderSidebar(features, devices, activeId, haConnected: haConnected)}
</aside>
<main class="panel">
$panelHtml
</main>
<script>
window.__YAHK_BEARER__ = '${_escapeJs(bearerToken)}';
window.__YAHK_PLUGIN_PREFIX__ = '${_escapeJs(pluginPrefix)}';
</script>
<script>$yahkJs</script>
</body>
</html>
''';
  }

  String _renderHaPrereqBanner(String pluginId) {
    final requiredMsg = _requiresHaMessages[pluginId];
    if (requiredMsg != null) {
      return '''
<div class="ha-prereq-banner required">
  <span>${_escape(requiredMsg)}</span>
  <a class="ha-prereq-cta" href="?panel=yahk.ha">Connect Home Assistant &rarr;</a>
</div>
''';
    }
    final partialMsg = _partialHaMessages[pluginId];
    if (partialMsg != null) {
      return '''
<div class="ha-prereq-banner partial">
  <span>${_escape(partialMsg)}</span>
  <a class="ha-prereq-cta" href="?panel=yahk.ha">Connect Home Assistant &rarr;</a>
</div>
''';
    }
    return '';
  }

  String _renderSidebar(
    List<YahkPlugin> features,
    List<YahkPlugin> devices,
    String selectedId, {
    required bool haConnected,
  }) {
    final buf = StringBuffer();
    if (features.isNotEmpty) {
      buf.writeln('<div class="category">FEATURES</div>');
      for (final p in features) {
        buf.writeln(_renderRow(p, selectedId, haConnected: haConnected));
      }
    }
    if (devices.isNotEmpty) {
      buf.writeln('<div class="category">DEVICE</div>');
      for (final p in devices) {
        buf.writeln(_renderRow(p, selectedId, haConnected: haConnected));
      }
    }
    return buf.toString();
  }

  String _renderRow(
    YahkPlugin p,
    String selectedId, {
    required bool haConnected,
  }) {
    final selected = p.id == selectedId ? 'row selected' : 'row';
    final tag = p.isCommunity
        ? '<span class="community-tag">community</span>'
        : (!haConnected && _requiresHaMessages.containsKey(p.id)
            ? '<span class="ha-dep-tag" title="Requires Home Assistant">HA</span>'
            : '');
    final icon = _iconSpan('row-icon', p.icon.codePoint);
    return '<a class="$selected" href="?panel=${p.id}">$icon${_escape(p.name)}$tag</a>';
  }
}

/// Renders a Material Icons glyph as an HTML entity inside a styled span.
///
/// A Flutter `IconData` is just a font codepoint; emitting it as `&#xNNNN;`
/// under the self-hosted MaterialIcons `@font-face` (see [yahkCss]) renders
/// the same glyph the on-device sidebar shows.
String _iconSpan(String cssClass, int codePoint) =>
    '<span class="$cssClass">&#x${codePoint.toRadixString(16)};</span>';

String _escape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _escapeJs(String s) => s
    .replaceAll('\\', '\\\\')
    .replaceAll("'", "\\'")
    .replaceAll('\n', '\\n');
