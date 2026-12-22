import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../screens/settings/photo_sources_section.dart';
import '../../services/immich_service.dart';
import '../../services/service_auth_linker.dart';
import '../framework/fields/password_setting_field.dart';
import '../framework/fields/text_setting_field.dart';
import '../framework/plugin_router.dart';
import '../framework/service_link_card.dart';
import '../framework/web_context.dart';
import '../yahk_plugin.dart';

/// Immich photo-server integration.
///
/// Owns the `immichUrl` + `immichApiKey` HubConfig fields, plus the
/// "What do you want to see?" live-preview photo builder that drives the
/// ambient carousel (the `photoSources` HubConfig field). On-device the
/// builder is [PhotoSourcesSection]; on the web portal it is rendered by
/// [buildSettingsHtml] and backed by the plugin routes below.
class ImmichPlugin extends YahkPlugin {
  @override
  String get id => 'yahk.immich';

  @override
  String get name => 'Immich';

  @override
  IconData get icon => Icons.photo_library;

  @override
  PluginCategory get category => PluginCategory.feature;

  @override
  int get order => 20;

  @override
  bool get isCommunity => false;

  @override
  PluginConfigStatus statusFor(HubConfig config) {
    if (config.immichUrl.isEmpty || config.immichApiKey.isEmpty) {
      return PluginConfigStatus.needsSetup;
    }
    return PluginConfigStatus.configured;
  }

  @override
  Widget buildSettingsWidget(WidgetRef ref) {
    return const _ImmichSettingsPanel();
  }

  @override
  String buildSettingsHtml(WebContext ctx) {
    final linked =
        ctx.config.immichUrl.isNotEmpty && ctx.config.immichApiKey.isNotEmpty;
    final urlHtml = const TextSettingField(
      configPath: 'immichUrl',
      label: 'Immich URL',
      hint: 'http://192.168.1.x:2283',
    ).buildHtml(ctx);
    final tokenHtml = const PasswordSettingField(
      configPath: 'immichApiKey',
      label: 'API Key',
      hint: 'Paste your Immich API key',
    ).buildHtml(ctx);
    return buildServiceLinkCardHtml(
          idPrefix: 'immich',
          serviceName: 'Immich',
          linked: linked,
          urlConfigPath: 'immichUrl',
          urlHtml: urlHtml,
          tokenHtml: tokenHtml,
          usernameLabel: 'Email',
          usernameHint: 'you@example.com',
          manualSummary: 'Or paste an Immich API key manually',
        ) +
        _buildPhotoSourcesHtml(linked: linked);
  }

  /// Routes backing Immich sign-in and the live-preview photo builder:
  ///   * POST link            — sign in once, mint a scoped API key, save config.
  ///   * POST disconnect      — clear `immichApiKey` while keeping `immichUrl`.
  ///   * GET  photo-sources   — live album/people lists (with thumbnail metadata)
  ///                            plus the current selection.
  ///   * POST photo-sources   — persist the chosen sources via updateConfig.
  ///   * GET  preview         — sample preview photos for the saved config.
  ///   * POST preview         — sample preview photos for a submitted config.
  ///   * GET  asset-thumb/:id — binary proxy for Immich asset thumbnails.
  ///   * GET  person-thumb/:id — binary proxy for Immich person face avatars.
  @override
  void registerHttpRoutes(PluginRouter router) {
    router.post('link', (req) async {
      final linker = req.readProvider(serviceAuthLinkerProvider);
      final url = (req.body['url'] as String?) ?? req.config.immichUrl;
      final username = (req.body['username'] as String?) ?? '';
      final password = (req.body['password'] as String?) ?? '';
      try {
        final result = await linker.linkImmich(
          rawUrl: url,
          email: username,
          password: password,
          keyName: yahkDeviceTokenName(req.config),
        );
        await req.updateConfig(
          (c) => c.copyWith(
            immichUrl: result.url,
            immichApiKey: result.token,
          ),
        );
        await req.respondJson({'status': 'linked', 'url': result.url});
      } on ServiceLinkException catch (e) {
        await req.respondError(400, e.message);
      }
    });

    router.post('disconnect', (req) async {
      await req.updateConfig((c) => c.copyWith(immichApiKey: ''));
      await req.respondJson({'status': 'disconnected'});
    });

    router.get('photo-sources', (req) async {
      final immich = req.readProvider(immichServiceProvider);

      List<Map<String, dynamic>> albums = const [];
      String? albumsError;
      try {
        albums = (await immich.listAlbums())
            .map((a) => {
                  'id': a.id,
                  'name': a.name,
                  'assetCount': a.assetCount,
                  'thumbnailAssetId': a.thumbnailAssetId,
                })
            .toList();
      } catch (_) {
        albumsError = "Couldn't load albums — check the Immich URL and key.";
      }

      List<Map<String, dynamic>> people = const [];
      String? peopleError;
      try {
        people = (await immich.listNamedPeople())
            .map((p) => {
                  'id': p.id,
                  'name': p.name,
                  'numberOfAssets': p.numberOfAssets,
                  'hasThumbnail':
                      p.thumbnailPath != null && p.thumbnailPath!.isNotEmpty,
                })
            .toList();
      } catch (_) {
        peopleError = "Couldn't load people — check the Immich URL and key.";
      }

      await req.respondJson({
        'selected': req.config.photoSources.toJson(),
        'albums': albums,
        'albumsError': albumsError,
        'people': people,
        'peopleError': peopleError,
      });
    });

    router.post('photo-sources', (req) async {
      final next = PhotoSourcesConfig.fromJson(req.body);
      await req.updateConfig((c) => c.copyWith(photoSources: next));
      await req.respondJson({'status': 'saved'});
    });

    router.get('preview', (req) async {
      final immich = req.readProvider(immichServiceProvider);
      final result = await immich.fetchPreview(
        req.config.photoSources,
        limit: 12,
      );
      await req.respondJson(result.toJson());
    });

    router.post('preview', (req) async {
      final immich = req.readProvider(immichServiceProvider);
      final cfg = req.body.isNotEmpty
          ? PhotoSourcesConfig.fromJson(req.body)
          : req.config.photoSources;
      final result = await immich.fetchPreview(cfg, limit: 12);
      await req.respondJson(result.toJson());
    });

    router.get('asset-thumb/:id', (req) async {
      final id = req.pathParams['id'] ?? '';
      if (!_isSafeId(id)) {
        await req.respondError(400, 'Invalid asset id');
        return;
      }
      final immich = req.readProvider(immichServiceProvider);
      final thumb = await immich.fetchAssetThumbnail(id);
      if (thumb == null) {
        await req.respondError(404, 'Thumbnail not found');
        return;
      }
      await _writeImageBytes(req, thumb.bytes, thumb.contentType);
    });

    router.get('person-thumb/:id', (req) async {
      final id = req.pathParams['id'] ?? '';
      if (!_isSafeId(id)) {
        await req.respondError(400, 'Invalid person id');
        return;
      }
      final immich = req.readProvider(immichServiceProvider);
      final thumb = await immich.fetchPersonThumbnail(id);
      if (thumb == null) {
        await req.respondError(404, 'Thumbnail not found');
        return;
      }
      await _writeImageBytes(req, thumb.bytes, thumb.contentType);
    });
  }

  static bool _isSafeId(String id) =>
      id.isNotEmpty &&
      !id.contains('/') &&
      !id.contains('\\') &&
      !id.contains('..');

  static Future<void> _writeImageBytes(
    PluginRequest req,
    List<int> bytes,
    String contentType,
  ) async {
    final res = req.raw.response;
    res.statusCode = 200;
    try {
      res.headers.contentType = ContentType.parse(contentType);
    } catch (_) {
      res.headers.contentType = ContentType('image', 'jpeg');
    }
    res.headers.set(HttpHeaders.cacheControlHeader, 'private, max-age=3600');
    res.headers.contentLength = bytes.length;
    res.add(bytes);
    await res.close();
  }
}

/// On-device Immich settings panel: gates the photo-source builder until
/// Immich is connected, and collapses URL + API key into a compact Connected
/// status bar once linked.
class _ImmichSettingsPanel extends ConsumerStatefulWidget {
  const _ImmichSettingsPanel();

  @override
  ConsumerState<_ImmichSettingsPanel> createState() =>
      _ImmichSettingsPanelState();
}

class _ImmichSettingsPanelState extends ConsumerState<_ImmichSettingsPanel> {
  bool _connectionExpanded = false;

  String _hostLabel(String rawUrl) {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed != null && parsed.host.isNotEmpty) {
      return parsed.hasPort ? '${parsed.host}:${parsed.port}' : parsed.host;
    }
    return rawUrl;
  }

  @override
  Widget build(BuildContext context) {
    final immichUrl = ref.watch(hubConfigProvider.select((c) => c.immichUrl));
    final immichApiKey =
        ref.watch(hubConfigProvider.select((c) => c.immichApiKey));
    final connected = immichUrl.isNotEmpty && immichApiKey.isNotEmpty;
    final c = context.yahkColors;

    if (!connected) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TextSettingField(
            configPath: 'immichUrl',
            label: 'Immich URL',
            hint: 'http://192.168.1.x:2283',
          ).buildWidget(ref),
          const PasswordSettingField(
            configPath: 'immichApiKey',
            label: 'API Key',
            hint: 'Paste your Immich API key',
          ).buildWidget(ref),
          const SizedBox(height: YahkSpacing.x3),
          Text(
            'Enter your Immich URL and API key to pick which photos appear on your display.',
            style: TextStyle(fontSize: YahkFont.body, color: c.textMuted),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: YahkSpacing.x4,
            vertical: YahkSpacing.x3,
          ),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.inkAt(0.12)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: c.success,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  Expanded(
                    child: Text(
                      'Connected to ${_hostLabel(immichUrl)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: YahkFont.body,
                        fontWeight: FontWeight.w500,
                        color: c.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  OutlinedButton.icon(
                    onPressed: () => setState(
                      () => _connectionExpanded = !_connectionExpanded,
                    ),
                    icon: Icon(
                      _connectionExpanded ? Icons.expand_less : Icons.tune,
                      size: 16,
                      color: c.text,
                    ),
                    label: Text(
                      _connectionExpanded ? 'Hide' : 'Connection',
                      style: TextStyle(
                        fontSize: YahkFont.caption,
                        color: c.text,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: c.inkAt(0.18)),
                      padding: const EdgeInsets.symmetric(
                        horizontal: YahkSpacing.x3,
                        vertical: YahkSpacing.x1,
                      ),
                      minimumSize: const Size(0, 34),
                    ),
                  ),
                ],
              ),
              if (_connectionExpanded) ...[
                const SizedBox(height: YahkSpacing.x3),
                Divider(height: 1, color: c.inkAt(0.10)),
                const SizedBox(height: YahkSpacing.x3),
                const TextSettingField(
                  configPath: 'immichUrl',
                  label: 'Immich URL',
                  hint: 'http://192.168.1.x:2283',
                ).buildWidget(ref),
                const PasswordSettingField(
                  configPath: 'immichApiKey',
                  label: 'API Key',
                  hint: 'Paste your Immich API key',
                ).buildWidget(ref),
                const SizedBox(height: YahkSpacing.x2),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      setState(() => _connectionExpanded = false);
                      ref
                          .read(hubConfigProvider.notifier)
                          .update((cfg) => cfg.copyWith(immichApiKey: ''));
                    },
                    icon: Icon(Icons.link_off, size: 16, color: c.danger),
                    label: Text(
                      'Disconnect',
                      style: TextStyle(color: c.danger),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: YahkSpacing.x5),
        const PhotoSourcesSection(),
      ],
    );
  }
}

/// Self-contained HTML + JS for the web "What do you want to see?" live-preview
/// photo builder. Hidden and inert when [linked] is false so unconfigured
/// setups never fire album/people/preview requests.
///
/// Always emits the hidden `data-config-path="photoSources"` marker so the web
/// parity drift-guard stays green; it carries `data-no-auto-save` because this
/// nested object is persisted through the `photo-sources` plugin route.
String _buildPhotoSourcesHtml({required bool linked}) {
  final linkedAttr = linked ? '1' : '0';
  final hiddenStyle = linked ? '' : ' style="display:none"';
  return '''
<input type="hidden" data-config-path="photoSources" data-no-auto-save>
<div id="photo-sources-builder" data-linked="$linkedAttr"$hiddenStyle>
$_photoSourcesBuilderBody
</div>
''';
}

const _photoSourcesBuilderBody = r'''
<style>
  #photo-sources-builder { margin-top: 8px; }
  #photo-sources-builder .ps-head { margin-bottom: 14px; }
  #photo-sources-builder .ps-title {
    font-size: 20px; font-weight: 700; color: var(--ink, #f8fafc); margin: 0 0 4px;
  }
  #photo-sources-builder .ps-sub {
    font-size: 13px; color: var(--mute, #94a3b8); margin: 0;
  }
  #photo-sources-builder .ps-card {
    background: var(--surface, #0e1016);
    border: 1px solid var(--rule-strong, rgba(255,255,255,0.12));
    border-radius: 14px; padding: 16px;
  }
  #photo-sources-builder .ps-preview-card { margin-bottom: 16px; }
  #photo-sources-builder .ps-preview-head {
    display: flex; align-items: center; justify-content: space-between;
    gap: 10px; margin-bottom: 12px; flex-wrap: wrap;
  }
  #photo-sources-builder .ps-preview-label {
    font-size: 14px; font-weight: 600; color: var(--ink, #f8fafc);
  }
  #photo-sources-builder .ps-btn-ghost {
    padding: 6px 12px; border-radius: 8px;
    background: transparent; border: 1px solid var(--rule-strong, rgba(255,255,255,0.16));
    color: var(--ink, #e2e8f0); font-size: 12.5px; cursor: pointer;
    display: inline-flex; align-items: center; gap: 6px;
  }
  #photo-sources-builder .ps-btn-ghost:hover:not(:disabled) {
    border-color: rgba(255,255,255,0.34); background: rgba(255,255,255,0.04);
  }
  #photo-sources-builder .ps-btn-ghost:disabled { opacity: 0.45; cursor: default; }
  #photo-sources-builder .ps-strip {
    display: flex; gap: 10px; overflow-x: auto; padding-bottom: 4px;
  }
  #photo-sources-builder .ps-thumb {
    position: relative; flex: 0 0 152px; height: 108px;
    border-radius: 10px; overflow: hidden;
    background: rgba(255,255,255,0.05);
    display: flex; align-items: center; justify-content: center;
  }
  #photo-sources-builder .ps-thumb img {
    width: 100%; height: 100%; object-fit: cover; display: block;
  }
  #photo-sources-builder .ps-badge {
    position: absolute; left: 6px; bottom: 6px; max-width: calc(100% - 12px);
    padding: 3px 8px; border-radius: 6px;
    background: rgba(0, 0, 0, 0.72); color: #f8fafc;
    font-size: 11px; font-weight: 500;
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }
  #photo-sources-builder .ps-empty {
    padding: 20px 14px; text-align: center; border-radius: 10px;
    background: rgba(255,255,255,0.03); border: 1px solid rgba(255,255,255,0.06);
    font-size: 13px; color: var(--mute, #94a3b8);
  }
  #photo-sources-builder .ps-empty.ps-err { color: #f87171; }
  #photo-sources-builder .ps-grid {
    display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px;
  }
  @media (max-width: 640px) {
    #photo-sources-builder .ps-grid { grid-template-columns: 1fr; }
  }
  #photo-sources-builder .ps-source-card {
    display: flex; flex-direction: column; gap: 10px;
    transition: border-color 140ms ease;
  }
  #photo-sources-builder .ps-source-card.active-memories { border-color: #4ade80; }
  #photo-sources-builder .ps-source-card.active-album { border-color: #646cff; }
  #photo-sources-builder .ps-source-card.active-people { border-color: #fbbf24; }
  #photo-sources-builder .ps-source-card.active-vibe { border-color: #a78bfa; }
  #photo-sources-builder .ps-card-top {
    display: flex; align-items: center; justify-content: space-between; gap: 8px;
  }
  #photo-sources-builder .ps-card-title {
    font-size: 15px; font-weight: 600; color: var(--ink, #f8fafc);
    display: flex; align-items: center; gap: 6px;
  }
  #photo-sources-builder .ps-count { color: var(--mute, #94a3b8); font-weight: 500; font-size: 13px; }
  #photo-sources-builder .ps-switch {
    position: relative; display: inline-block; width: 40px; height: 22px; flex-shrink: 0;
  }
  #photo-sources-builder .ps-switch input { opacity: 0; width: 0; height: 0; }
  #photo-sources-builder .ps-slider {
    position: absolute; inset: 0; border-radius: 999px; cursor: pointer;
    background: rgba(255,255,255,0.18); transition: background 140ms ease;
  }
  #photo-sources-builder .ps-slider:before {
    content: ''; position: absolute; left: 3px; top: 3px;
    width: 16px; height: 16px; border-radius: 50%; background: #fff;
    transition: transform 140ms ease;
  }
  #photo-sources-builder .ps-switch input:checked + .ps-slider { background: #646cff; }
  #photo-sources-builder .ps-switch input:checked + .ps-slider:before { transform: translateX(18px); }
  #photo-sources-builder .ps-pill-toggle {
    display: inline-flex; align-items: center; gap: 8px;
    padding: 6px 12px; border-radius: 999px; cursor: pointer; width: fit-content;
    border: 1px solid rgba(255,255,255,0.16); background: rgba(255,255,255,0.04);
    font-size: 12.5px; color: var(--ink, #e2e8f0);
  }
  #photo-sources-builder .ps-pill-toggle input { accent-color: #646cff; }
  #photo-sources-builder .ps-mini-row { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }
  #photo-sources-builder .ps-mini-cover {
    width: 34px; height: 34px; border-radius: 7px; overflow: hidden;
    background: rgba(255,255,255,0.08); display: flex; align-items: center; justify-content: center;
    font-size: 12px; color: var(--mute, #94a3b8);
  }
  #photo-sources-builder .ps-mini-cover img { width: 100%; height: 100%; object-fit: cover; }
  #photo-sources-builder .ps-mini-avatar {
    width: 34px; height: 34px; border-radius: 50%; overflow: hidden;
    background: rgba(255,255,255,0.10); display: flex; align-items: center; justify-content: center;
    font-size: 12px; font-weight: 600; color: var(--ink, #e2e8f0);
  }
  #photo-sources-builder .ps-mini-avatar img { width: 100%; height: 100%; object-fit: cover; }
  #photo-sources-builder .ps-hint { font-size: 12px; color: var(--mute, #94a3b8); line-height: 1.4; }
  #photo-sources-builder .ps-hint.ps-warn { color: #fbbf24; }
  #photo-sources-builder .ps-hint.ps-err { color: #f87171; }
  #photo-sources-builder .ps-text {
    width: 100%; padding: 9px 11px; background: #161618;
    border: 1px solid #333; border-radius: 8px; color: #e0e0e0;
    font-size: 13.5px; outline: none; box-sizing: border-box;
  }
  #photo-sources-builder .ps-text:focus { border-color: #646cff; }
  #photo-sources-builder .ps-chips { display: flex; flex-wrap: wrap; gap: 6px; }
  #photo-sources-builder .ps-vibe-chip {
    padding: 4px 10px; border-radius: 999px; font-size: 12px; cursor: pointer;
    background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.14);
    color: var(--ink, #e2e8f0);
  }
  #photo-sources-builder .ps-vibe-chip.active {
    background: #646cff; border-color: #646cff; color: #fff;
  }
  #photo-sources-builder .ps-mix-card { margin-top: 14px; }
  #photo-sources-builder .ps-mix-bar {
    display: flex; height: 10px; border-radius: 6px; overflow: hidden; gap: 2px;
    margin: 10px 0 12px;
  }
  #photo-sources-builder .ps-mix-controls {
    display: flex; flex-wrap: wrap; gap: 14px 22px; align-items: center;
  }
  #photo-sources-builder .ps-mix-item {
    display: inline-flex; align-items: center; gap: 8px; font-size: 13px; color: var(--ink, #f8fafc);
  }
  #photo-sources-builder .ps-dot { width: 10px; height: 10px; border-radius: 50%; flex-shrink: 0; }
  #photo-sources-builder .ps-step-btn {
    width: 26px; height: 26px; border-radius: 50%;
    background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.18);
    color: var(--ink, #f8fafc); font-size: 15px; line-height: 1; cursor: pointer;
    display: inline-flex; align-items: center; justify-content: center;
  }
  #photo-sources-builder .ps-step-btn:disabled { opacity: 0.35; cursor: default; }
  #photo-sources-builder .ps-picker-panel {
    margin-top: 10px; padding-top: 10px;
    border-top: 1px solid rgba(255,255,255,0.10);
  }
  #photo-sources-builder .ps-picker-list {
    max-height: 220px; overflow-y: auto; margin-top: 8px;
    display: flex; flex-direction: column; gap: 6px;
  }
  #photo-sources-builder .ps-picker-row {
    display: flex; align-items: center; gap: 10px;
    padding: 6px 8px; border-radius: 8px; cursor: pointer;
    background: rgba(255,255,255,0.03); border: 1px solid transparent;
  }
  #photo-sources-builder .ps-picker-row:hover { background: rgba(255,255,255,0.07); }
  #photo-sources-builder .ps-picker-row.selected { border-color: rgba(100,108,255,0.55); }
  #photo-sources-builder .ps-picker-meta { flex: 1; min-width: 0; }
  #photo-sources-builder .ps-picker-name {
    font-size: 13px; color: var(--ink, #f8fafc);
    white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
  }
  #photo-sources-builder .ps-picker-sub { font-size: 11.5px; color: var(--mute, #94a3b8); }
</style>
<div class="ps-head">
  <h3 class="ps-title">What do you want to see?</h3>
  <p class="ps-sub">Choose photo sources to rotate on your display</p>
</div>
<div id="photo-sources-picker">Loading photo sources…</div>
<script>
(function () {
  var builder = document.getElementById('photo-sources-builder');
  var root = document.getElementById('photo-sources-picker');
  if (!builder || !root) return;
  if (builder.getAttribute('data-linked') !== '1') return;

  var state = null;
  var albums = [];
  var albumsError = null;
  var people = [];
  var peopleError = null;
  var preview = { items: [], totalCount: 0 };
  var previewLoading = false;
  var previewError = null;
  var previewGen = 0;
  var saveTimer = null;
  var previewTimer = null;
  var openPicker = null; // 'albums' | 'people' | null
  var pickerFilter = '';
  var thumbCache = {}; // key -> Promise<string | null>
  var VIBE_SUGGESTIONS = ['beach', 'sunset', 'snow', 'pets'];

  function authFetchThumb(path) {
    if (!thumbCache[path]) {
      thumbCache[path] = fetch(window.__YAHK_PLUGIN_PREFIX__ + path, {
        headers: { 'Authorization': 'Bearer ' + (window.__YAHK_BEARER__ || '') },
      }).then(function (res) {
        if (!res.ok) return null;
        return res.blob().then(function (blob) { return URL.createObjectURL(blob); });
      }).catch(function () { return null; });
    }
    return thumbCache[path];
  }

  function mountAuthImg(container, path, fallbackText) {
    authFetchThumb(path).then(function (url) {
      if (!url) {
        if (fallbackText) container.textContent = fallbackText;
        return;
      }
      container.textContent = '';
      var img = document.createElement('img');
      img.src = url;
      img.alt = '';
      container.appendChild(img);
    });
  }

  function activeSourceCount() {
    var n = 0;
    if (state.memoriesEnabled) n++;
    if (state.albumEnabled && state.albumIds.length) n++;
    if (state.peopleEnabled && state.personIds.length) n++;
    if (state.smartSearchEnabled && state.smartSearchQuery) n++;
    return n;
  }

  function commit(refreshPreviewNow) {
    state.albumId = state.albumIds.length ? state.albumIds[0] : '';
    yahk.action('photo-sources', state).catch(function (e) {
      console.error('photo-sources save failed', e);
    });
    if (refreshPreviewNow !== false) schedulePreview(false);
  }

  function scheduleCommit() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(function () { commit(true); }, 550);
  }

  function schedulePreview(immediate) {
    clearTimeout(previewTimer);
    if (activeSourceCount() === 0) {
      previewGen++;
      preview = { items: [], totalCount: 0 };
      previewLoading = false;
      previewError = null;
      renderPreviewOnly();
      return;
    }
    if (immediate) fetchPreview();
    else previewTimer = setTimeout(fetchPreview, 250);
  }

  function fetchPreview() {
    var gen = ++previewGen;
    previewLoading = true;
    previewError = null;
    renderPreviewOnly();
    yahk.action('preview', state).then(function (data) {
      if (gen !== previewGen) return;
      preview = {
        items: (data && data.items) || [],
        totalCount: (data && data.totalCount) || 0,
      };
      previewLoading = false;
      renderPreviewOnly();
    }).catch(function () {
      if (gen !== previewGen) return;
      previewError = "Couldn't load preview.";
      previewLoading = false;
      renderPreviewOnly();
    });
  }

  function makeSwitch(checked, onChange) {
    var wrap = document.createElement('label');
    wrap.className = 'ps-switch';
    var input = document.createElement('input');
    input.type = 'checkbox';
    input.checked = checked;
    input.addEventListener('change', function () { onChange(input.checked); });
    var slider = document.createElement('span');
    slider.className = 'ps-slider';
    wrap.appendChild(input);
    wrap.appendChild(slider);
    return wrap;
  }

  function buildPreviewCard() {
    var card = document.createElement('div');
    card.id = 'ps-preview-card';
    card.className = 'ps-card ps-preview-card';

    var head = document.createElement('div');
    head.className = 'ps-preview-head';
    var lbl = document.createElement('div');
    lbl.className = 'ps-preview-label';
    var countText = preview.totalCount > 0
      ? ' (' + preview.totalCount + (preview.totalCount === 1 ? ' photo)' : ' photos)')
      : '';
    lbl.textContent = 'Previewing your rotation' + countText;
    head.appendChild(lbl);

    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'ps-btn-ghost';
    btn.textContent = previewLoading ? 'Refreshing…' : 'Refresh';
    btn.disabled = activeSourceCount() === 0 || previewLoading;
    btn.addEventListener('click', function () { schedulePreview(true); });
    head.appendChild(btn);
    card.appendChild(head);

    if (activeSourceCount() === 0) {
      var empty = document.createElement('div');
      empty.className = 'ps-empty';
      empty.textContent = 'Pick at least one source below';
      card.appendChild(empty);
    } else if (previewLoading && !preview.items.length) {
      var loading = document.createElement('div');
      loading.className = 'ps-empty';
      loading.textContent = 'Loading preview…';
      card.appendChild(loading);
    } else if (previewError) {
      var err = document.createElement('div');
      err.className = 'ps-empty ps-err';
      err.textContent = previewError;
      card.appendChild(err);
    } else if (!preview.items.length) {
      var none = document.createElement('div');
      none.className = 'ps-empty';
      none.textContent = 'No sample photos found for your current selection yet.';
      card.appendChild(none);
    } else {
      var strip = document.createElement('div');
      strip.className = 'ps-strip';
      preview.items.forEach(function (item) {
        var tile = document.createElement('div');
        tile.className = 'ps-thumb';
        var imgSlot = document.createElement('div');
        imgSlot.style.cssText = 'width:100%;height:100%;display:flex;align-items:center;justify-content:center;';
        mountAuthImg(imgSlot, '/asset-thumb/' + encodeURIComponent(item.assetId), '');
        tile.appendChild(imgSlot);
        var badge = document.createElement('div');
        badge.className = 'ps-badge';
        badge.textContent = item.sourceLabel || '';
        tile.appendChild(badge);
        strip.appendChild(tile);
      });
      card.appendChild(strip);
    }
    return card;
  }

  function renderPreviewOnly() {
    var existing = document.getElementById('ps-preview-card');
    if (existing && existing.parentNode) {
      existing.parentNode.replaceChild(buildPreviewCard(), existing);
    }
  }

  function buildOnThisDayCard() {
    var card = document.createElement('div');
    card.className = 'ps-card ps-source-card' + (state.memoriesEnabled ? ' active-memories' : '');
    var top = document.createElement('div');
    top.className = 'ps-card-top';
    var title = document.createElement('div');
    title.className = 'ps-card-title';
    title.textContent = 'On This Day';
    top.appendChild(title);
    top.appendChild(makeSwitch(state.memoriesEnabled, function (v) {
      state.memoriesEnabled = v; commit(); render();
    }));
    card.appendChild(top);

    if (state.memoriesEnabled) {
      var pill = document.createElement('label');
      pill.className = 'ps-pill-toggle';
      var cb = document.createElement('input');
      cb.type = 'checkbox';
      cb.checked = state.memoriesPreferFaces;
      cb.addEventListener('change', function () {
        state.memoriesPreferFaces = cb.checked; commit();
      });
      var txt = document.createElement('span');
      txt.textContent = 'Prefer faces';
      pill.appendChild(cb);
      pill.appendChild(txt);
      card.appendChild(pill);
      var hint = document.createElement('div');
      hint.className = 'ps-hint';
      hint.textContent = 'Unnamed faces count. If no faces are detected, all memories are eligible.';
      card.appendChild(hint);
    } else {
      var offHint = document.createElement('div');
      offHint.className = 'ps-hint';
      offHint.textContent = 'Memories from this date in previous years';
      card.appendChild(offHint);
    }
    return card;
  }

  function buildAlbumsCard() {
    var card = document.createElement('div');
    card.className = 'ps-card ps-source-card' + (state.albumEnabled ? ' active-album' : '');
    var top = document.createElement('div');
    top.className = 'ps-card-top';
    var title = document.createElement('div');
    title.className = 'ps-card-title';
    title.textContent = 'Albums';
    if (state.albumIds.length) {
      var cnt = document.createElement('span');
      cnt.className = 'ps-count';
      cnt.textContent = '· ' + state.albumIds.length;
      title.appendChild(cnt);
    }
    top.appendChild(title);
    top.appendChild(makeSwitch(state.albumEnabled, function (v) {
      state.albumEnabled = v; commit(); render();
    }));
    card.appendChild(top);

    var selectedAlbums = albums.filter(function (a) {
      return state.albumIds.indexOf(a.id) !== -1;
    });
    if (albumsError) {
      var err = document.createElement('div');
      err.className = 'ps-hint ps-err';
      err.textContent = albumsError;
      card.appendChild(err);
    } else if (selectedAlbums.length) {
      var row = document.createElement('div');
      row.className = 'ps-mini-row';
      selectedAlbums.slice(0, 3).forEach(function (a) {
        var box = document.createElement('div');
        box.className = 'ps-mini-cover';
        if (a.thumbnailAssetId) {
          mountAuthImg(box, '/asset-thumb/' + encodeURIComponent(a.thumbnailAssetId), '▣');
        } else {
          box.textContent = '▣';
        }
        row.appendChild(box);
      });
      if (selectedAlbums.length > 3) {
        var more = document.createElement('span');
        more.className = 'ps-hint';
        more.textContent = '+' + (selectedAlbums.length - 3);
        row.appendChild(more);
      }
      card.appendChild(row);
      var names = document.createElement('div');
      names.className = 'ps-hint';
      names.textContent = selectedAlbums.map(function (a) { return a.name; }).join(', ');
      card.appendChild(names);
    } else if (state.albumEnabled) {
      var warn = document.createElement('div');
      warn.className = 'ps-hint ps-warn';
      warn.textContent = 'Pick at least one album';
      card.appendChild(warn);
    } else {
      var sub = document.createElement('div');
      sub.className = 'ps-hint';
      sub.textContent = 'Curated albums from your library';
      card.appendChild(sub);
    }

    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'ps-btn-ghost';
    btn.textContent = openPicker === 'albums'
      ? 'Hide album picker'
      : (state.albumIds.length ? 'Edit albums' : 'Choose albums');
    btn.addEventListener('click', function () {
      openPicker = openPicker === 'albums' ? null : 'albums';
      pickerFilter = '';
      render();
    });
    card.appendChild(btn);

    if (openPicker === 'albums') {
      card.appendChild(buildAlbumPickerPanel());
    }
    return card;
  }

  function buildAlbumPickerPanel() {
    var panel = document.createElement('div');
    panel.className = 'ps-picker-panel';
    var search = document.createElement('input');
    search.type = 'text';
    search.className = 'ps-text';
    search.placeholder = 'Filter albums…';
    search.value = pickerFilter;
    var list = document.createElement('div');
    list.className = 'ps-picker-list';

    function fillList() {
      list.textContent = '';
      var q = pickerFilter.toLowerCase();
      var matches = albums.filter(function (a) {
        return !q || a.name.toLowerCase().indexOf(q) !== -1;
      });
      if (!matches.length) {
        var empty = document.createElement('div');
        empty.className = 'ps-hint';
        empty.textContent = albums.length ? 'No matching albums.' : 'No albums found in Immich.';
        list.appendChild(empty);
        return;
      }
      matches.forEach(function (a) {
        var checked = state.albumIds.indexOf(a.id) !== -1;
        var row = document.createElement('label');
        row.className = 'ps-picker-row' + (checked ? ' selected' : '');
        var cover = document.createElement('div');
        cover.className = 'ps-mini-cover';
        if (a.thumbnailAssetId) {
          mountAuthImg(cover, '/asset-thumb/' + encodeURIComponent(a.thumbnailAssetId), '▣');
        } else {
          cover.textContent = '▣';
        }
        var meta = document.createElement('div');
        meta.className = 'ps-picker-meta';
        var nm = document.createElement('div');
        nm.className = 'ps-picker-name';
        nm.textContent = a.name;
        var ct = document.createElement('div');
        ct.className = 'ps-picker-sub';
        ct.textContent = a.assetCount + (a.assetCount === 1 ? ' photo' : ' photos');
        meta.appendChild(nm);
        meta.appendChild(ct);
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = checked;
        cb.addEventListener('change', function () {
          var idx = state.albumIds.indexOf(a.id);
          if (cb.checked) {
            if (idx === -1) state.albumIds.push(a.id);
            state.albumEnabled = true;
          } else if (idx !== -1) {
            state.albumIds.splice(idx, 1);
          }
          commit();
          render();
        });
        row.appendChild(cover);
        row.appendChild(meta);
        row.appendChild(cb);
        list.appendChild(row);
      });
    }

    search.addEventListener('input', function () {
      pickerFilter = search.value.trim();
      fillList();
    });
    panel.appendChild(search);
    panel.appendChild(list);
    fillList();
    return panel;
  }

  function buildPeopleCard() {
    var card = document.createElement('div');
    card.className = 'ps-card ps-source-card' + (state.peopleEnabled ? ' active-people' : '');
    var top = document.createElement('div');
    top.className = 'ps-card-top';
    var title = document.createElement('div');
    title.className = 'ps-card-title';
    title.textContent = 'People';
    if (state.personIds.length) {
      var cnt = document.createElement('span');
      cnt.className = 'ps-count';
      cnt.textContent = '· ' + state.personIds.length;
      title.appendChild(cnt);
    }
    top.appendChild(title);
    top.appendChild(makeSwitch(state.peopleEnabled, function (v) {
      state.peopleEnabled = v; commit(); render();
    }));
    card.appendChild(top);

    var selectedPeople = people.filter(function (p) {
      return state.personIds.indexOf(p.id) !== -1;
    });
    if (peopleError) {
      var err = document.createElement('div');
      err.className = 'ps-hint ps-err';
      err.textContent = peopleError;
      card.appendChild(err);
    } else if (selectedPeople.length) {
      var row = document.createElement('div');
      row.className = 'ps-mini-row';
      selectedPeople.slice(0, 4).forEach(function (p) {
        var av = document.createElement('div');
        av.className = 'ps-mini-avatar';
        var initial = (p.name || '?').charAt(0).toUpperCase();
        av.textContent = initial;
        if (p.hasThumbnail) {
          mountAuthImg(av, '/person-thumb/' + encodeURIComponent(p.id), initial);
        }
        row.appendChild(av);
      });
      if (selectedPeople.length > 4) {
        var more = document.createElement('span');
        more.className = 'ps-hint';
        more.textContent = '+' + (selectedPeople.length - 4);
        row.appendChild(more);
      }
      card.appendChild(row);
      var names = document.createElement('div');
      names.className = 'ps-hint';
      names.textContent = selectedPeople.map(function (p) { return p.name; }).join(', ');
      card.appendChild(names);
    } else if (state.peopleEnabled) {
      var warn = document.createElement('div');
      warn.className = 'ps-hint ps-warn';
      warn.textContent = 'Pick at least one person';
      card.appendChild(warn);
    } else {
      var sub = document.createElement('div');
      sub.className = 'ps-hint';
      sub.textContent = 'Feature photos of favorite people';
      card.appendChild(sub);
    }

    var btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'ps-btn-ghost';
    btn.textContent = openPicker === 'people'
      ? 'Hide people picker'
      : (state.personIds.length ? 'Edit people' : 'Choose people');
    btn.addEventListener('click', function () {
      openPicker = openPicker === 'people' ? null : 'people';
      pickerFilter = '';
      render();
    });
    card.appendChild(btn);

    if (openPicker === 'people') {
      card.appendChild(buildPeoplePickerPanel());
    }
    return card;
  }

  function buildPeoplePickerPanel() {
    var panel = document.createElement('div');
    panel.className = 'ps-picker-panel';
    var search = document.createElement('input');
    search.type = 'text';
    search.className = 'ps-text';
    search.placeholder = 'Filter people…';
    search.value = pickerFilter;
    var list = document.createElement('div');
    list.className = 'ps-picker-list';

    function fillList() {
      list.textContent = '';
      var q = pickerFilter.toLowerCase();
      var matches = people.filter(function (p) {
        return !q || p.name.toLowerCase().indexOf(q) !== -1;
      });
      if (!matches.length) {
        var empty = document.createElement('div');
        empty.className = 'ps-hint';
        empty.textContent = people.length
          ? 'No matching people.'
          : 'No named people found in Immich. Tag faces in Immich first.';
        list.appendChild(empty);
        return;
      }
      matches.forEach(function (p) {
        var checked = state.personIds.indexOf(p.id) !== -1;
        var row = document.createElement('label');
        row.className = 'ps-picker-row' + (checked ? ' selected' : '');
        var av = document.createElement('div');
        av.className = 'ps-mini-avatar';
        var initial = (p.name || '?').charAt(0).toUpperCase();
        av.textContent = initial;
        if (p.hasThumbnail) {
          mountAuthImg(av, '/person-thumb/' + encodeURIComponent(p.id), initial);
        }
        var meta = document.createElement('div');
        meta.className = 'ps-picker-meta';
        var nm = document.createElement('div');
        nm.className = 'ps-picker-name';
        nm.textContent = p.name;
        var ct = document.createElement('div');
        ct.className = 'ps-picker-sub';
        ct.textContent = p.numberOfAssets + (p.numberOfAssets === 1 ? ' photo' : ' photos');
        meta.appendChild(nm);
        meta.appendChild(ct);
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.checked = checked;
        cb.addEventListener('change', function () {
          var idx = state.personIds.indexOf(p.id);
          if (cb.checked) {
            if (idx === -1) state.personIds.push(p.id);
            state.peopleEnabled = true;
          } else if (idx !== -1) {
            state.personIds.splice(idx, 1);
          }
          commit();
          render();
        });
        row.appendChild(av);
        row.appendChild(meta);
        row.appendChild(cb);
        list.appendChild(row);
      });
    }

    search.addEventListener('input', function () {
      pickerFilter = search.value.trim();
      fillList();
    });
    panel.appendChild(search);
    panel.appendChild(list);
    fillList();
    return panel;
  }

  function buildVibeCard() {
    var card = document.createElement('div');
    card.className = 'ps-card ps-source-card' + (state.smartSearchEnabled ? ' active-vibe' : '');
    var top = document.createElement('div');
    top.className = 'ps-card-top';
    var title = document.createElement('div');
    title.className = 'ps-card-title';
    title.textContent = 'By Vibe / Scene';
    top.appendChild(title);
    top.appendChild(makeSwitch(state.smartSearchEnabled, function (v) {
      state.smartSearchEnabled = v; commit(); render();
    }));
    card.appendChild(top);

    if (state.smartSearchEnabled) {
      var input = document.createElement('input');
      input.type = 'text';
      input.className = 'ps-text';
      input.value = state.smartSearchQuery;
      input.placeholder = 'e.g. beach, sunset, autumn leaves';
      input.addEventListener('input', function () {
        state.smartSearchQuery = input.value;
        scheduleCommit();
      });
      card.appendChild(input);

      if (!state.smartSearchQuery) {
        var warn = document.createElement('div');
        warn.className = 'ps-hint ps-warn';
        warn.textContent = 'Enter a visual concept or pick a suggestion below';
        card.appendChild(warn);
      }

      var chips = document.createElement('div');
      chips.className = 'ps-chips';
      VIBE_SUGGESTIONS.forEach(function (term) {
        var chip = document.createElement('button');
        chip.type = 'button';
        chip.className = 'ps-vibe-chip' +
          (state.smartSearchQuery.trim().toLowerCase() === term ? ' active' : '');
        chip.textContent = term;
        chip.addEventListener('click', function () {
          state.smartSearchQuery = term;
          state.smartSearchEnabled = true;
          commit();
          render();
        });
        chips.appendChild(chip);
      });
      card.appendChild(chips);
    } else {
      var sub = document.createElement('div');
      sub.className = 'ps-hint';
      sub.textContent = 'Search by mood or scene (e.g. beach, sunset)';
      card.appendChild(sub);
    }
    return card;
  }

  function buildMixBalanceCard() {
    var entries = [];
    if (state.memoriesEnabled) {
      entries.push({ label: 'On This Day', key: 'memoriesWeight', color: '#4ade80' });
    }
    if (state.albumEnabled && state.albumIds.length) {
      entries.push({ label: 'Albums', key: 'albumWeight', color: '#646cff' });
    }
    if (state.peopleEnabled && state.personIds.length) {
      entries.push({ label: 'People', key: 'peopleWeight', color: '#fbbf24' });
    }
    if (state.smartSearchEnabled && state.smartSearchQuery) {
      entries.push({ label: 'By Vibe', key: 'smartSearchWeight', color: '#a78bfa' });
    }
    var totalWeight = entries.reduce(function (sum, e) { return sum + (state[e.key] || 1); }, 0);

    var card = document.createElement('div');
    card.className = 'ps-card ps-mix-card';
    var title = document.createElement('div');
    title.className = 'ps-card-title';
    title.textContent = 'Mix balance';
    card.appendChild(title);

    var bar = document.createElement('div');
    bar.className = 'ps-mix-bar';
    entries.forEach(function (e) {
      var seg = document.createElement('div');
      seg.style.flex = String(state[e.key] || 1);
      seg.style.background = e.color;
      bar.appendChild(seg);
    });
    card.appendChild(bar);

    var controls = document.createElement('div');
    controls.className = 'ps-mix-controls';
    entries.forEach(function (e) {
      var w = state[e.key] || 1;
      var pct = Math.round((w / totalWeight) * 100);
      var item = document.createElement('div');
      item.className = 'ps-mix-item';
      var dot = document.createElement('span');
      dot.className = 'ps-dot';
      dot.style.background = e.color;
      var lbl = document.createElement('span');
      lbl.textContent = e.label + ' · ' + pct + '%';

      var dec = document.createElement('button');
      dec.type = 'button';
      dec.className = 'ps-step-btn';
      dec.textContent = '−';
      dec.disabled = w <= 1;
      dec.addEventListener('click', function () {
        state[e.key] = Math.max(1, w - 1); commit(); render();
      });

      var inc = document.createElement('button');
      inc.type = 'button';
      inc.className = 'ps-step-btn';
      inc.textContent = '+';
      inc.disabled = w >= 5;
      inc.addEventListener('click', function () {
        state[e.key] = Math.min(5, w + 1); commit(); render();
      });

      item.appendChild(dot);
      item.appendChild(lbl);
      item.appendChild(dec);
      item.appendChild(inc);
      controls.appendChild(item);
    });
    card.appendChild(controls);

    var note = document.createElement('div');
    note.className = 'ps-hint';
    note.style.marginTop = '8px';
    note.textContent = 'Photos cycle through enabled sources proportionally.';
    card.appendChild(note);
    return card;
  }

  function render() {
    root.textContent = '';
    root.appendChild(buildPreviewCard());
    var grid = document.createElement('div');
    grid.className = 'ps-grid';
    grid.appendChild(buildOnThisDayCard());
    grid.appendChild(buildAlbumsCard());
    grid.appendChild(buildPeopleCard());
    grid.appendChild(buildVibeCard());
    root.appendChild(grid);
    if (activeSourceCount() >= 2) {
      root.appendChild(buildMixBalanceCard());
    }
  }

  function load() {
    yahk.action('photo-sources').then(function (data) {
      state = data.selected || {};
      if (state.memoriesEnabled === undefined) state.memoriesEnabled = true;
      if (state.memoriesPreferFaces === undefined) state.memoriesPreferFaces = false;
      if (state.albumEnabled === undefined) state.albumEnabled = false;
      if (!Array.isArray(state.albumIds)) {
        state.albumIds = state.albumId ? [state.albumId] : [];
      }
      if (state.albumId === undefined) state.albumId = state.albumIds[0] || '';
      if (state.peopleEnabled === undefined) state.peopleEnabled = false;
      if (!Array.isArray(state.personIds)) state.personIds = [];
      if (state.smartSearchEnabled === undefined) state.smartSearchEnabled = false;
      if (state.smartSearchQuery === undefined) state.smartSearchQuery = '';
      if (state.memoriesWeight === undefined) state.memoriesWeight = 1;
      if (state.albumWeight === undefined) state.albumWeight = 1;
      if (state.peopleWeight === undefined) state.peopleWeight = 1;
      if (state.smartSearchWeight === undefined) state.smartSearchWeight = 1;
      albums = data.albums || [];
      albumsError = data.albumsError;
      people = data.people || [];
      peopleError = data.peopleError;
      render();
      schedulePreview(true);
    }).catch(function (e) {
      root.textContent = 'Failed to load photo sources.';
      console.error(e);
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', load);
  } else {
    load();
  }
})();
</script>
''';
