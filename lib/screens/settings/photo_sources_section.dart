import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../models/immich_album.dart';
import '../../models/immich_person.dart';
import '../../services/immich_service.dart';

/// Debounce delay before a smart-search query keystroke is persisted.
/// Persisting commits to [PhotoSourcesConfig], which re-creates
/// [immichServiceProvider] and fires `POST /api/search/smart` — so we wait
/// until the user stops typing rather than spamming CLIP on every keystroke.
const _smartSearchDebounce = Duration(milliseconds: 600);

const _vibeSuggestions = ['beach', 'sunset', 'snow', 'pets'];

/// "What do you want to see?" live-preview builder for choosing which Immich
/// sources feed the ambient photo carousel.
class PhotoSourcesSection extends ConsumerStatefulWidget {
  const PhotoSourcesSection({super.key});

  @override
  ConsumerState<PhotoSourcesSection> createState() =>
      _PhotoSourcesSectionState();
}

class _PhotoSourcesSectionState extends ConsumerState<PhotoSourcesSection> {
  List<ImmichAlbum> _albums = const [];
  bool _albumsLoading = true;
  String? _albumsError;

  List<ImmichPerson> _people = const [];
  bool _peopleLoading = true;
  String? _peopleError;

  ImmichPreviewResult _preview = const ImmichPreviewResult();
  bool _previewLoading = false;
  String? _previewError;
  int _previewGeneration = 0;
  PhotoSourcesConfig? _lastPreviewConfig;

  late final TextEditingController _smartSearchController;
  Timer? _smartSearchTimer;
  Timer? _previewDebounce;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(hubConfigProvider).photoSources;
    _smartSearchController =
        TextEditingController(text: initial.smartSearchQuery);
    _loadMetadata();
    _schedulePreview(initial, immediate: true);
  }

  @override
  void dispose() {
    _smartSearchTimer?.cancel();
    _previewDebounce?.cancel();
    _smartSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadMetadata() async {
    final svc = ref.read(immichServiceProvider);
    setState(() {
      _albumsLoading = true;
      _albumsError = null;
      _peopleLoading = true;
      _peopleError = null;
    });

    await Future.wait([
      svc.listAlbums().then((albums) {
        if (!mounted) return;
        setState(() {
          _albums = albums;
          _albumsLoading = false;
        });
      }).catchError((Object _) {
        if (!mounted) return;
        setState(() {
          _albumsError = "Couldn't load albums — check your Immich connection.";
          _albumsLoading = false;
        });
      }),
      svc.listNamedPeople().then((people) {
        if (!mounted) return;
        setState(() {
          _people = people;
          _peopleLoading = false;
        });
      }).catchError((Object _) {
        if (!mounted) return;
        setState(() {
          _peopleError = "Couldn't load people — check your Immich connection.";
          _peopleLoading = false;
        });
      }),
    ]);
  }

  void _schedulePreview(
    PhotoSourcesConfig config, {
    bool immediate = false,
  }) {
    _lastPreviewConfig = config;
    _previewDebounce?.cancel();
    if (config.activeSourceCount == 0) {
      _previewGeneration++;
      if (mounted) {
        setState(() {
          _preview = const ImmichPreviewResult();
          _previewLoading = false;
          _previewError = null;
        });
      }
      return;
    }
    if (immediate) {
      _fetchPreview(config);
    } else {
      _previewDebounce = Timer(
        const Duration(milliseconds: 250),
        () => _fetchPreview(config),
      );
    }
  }

  Future<void> _fetchPreview(PhotoSourcesConfig config) async {
    final gen = ++_previewGeneration;
    if (mounted) {
      setState(() {
        _previewLoading = true;
        _previewError = null;
      });
    }
    final svc = ref.read(immichServiceProvider);
    final albumNames = {for (final a in _albums) a.id: a.name};
    final personNames = {for (final p in _people) p.id: p.name};
    try {
      final result = await svc.fetchPreview(
        config,
        limit: 12,
        albumNames: albumNames,
        personNames: personNames,
      );
      if (!mounted || gen != _previewGeneration) return;
      setState(() {
        _preview = result;
        _previewLoading = false;
      });
    } catch (_) {
      if (!mounted || gen != _previewGeneration) return;
      setState(() {
        _previewError = "Couldn't load preview.";
        _previewLoading = false;
      });
    }
  }

  void _update(PhotoSourcesConfig next) {
    ref
        .read(hubConfigProvider.notifier)
        .update((c) => c.copyWith(photoSources: next));
  }

  void _onSmartSearchChanged(String value) {
    _smartSearchTimer?.cancel();
    _smartSearchTimer = Timer(_smartSearchDebounce, () {
      final current = ref.read(hubConfigProvider).photoSources;
      _update(current.copyWith(smartSearchQuery: value));
    });
  }

  void _applyVibeSuggestion(String term) {
    _smartSearchTimer?.cancel();
    _smartSearchController.text = term;
    _smartSearchController.selection =
        TextSelection.collapsed(offset: term.length);
    final current = ref.read(hubConfigProvider).photoSources;
    _update(current.copyWith(
      smartSearchEnabled: true,
      smartSearchQuery: term,
    ));
  }

  Future<void> _openAlbumPicker(PhotoSourcesConfig config) async {
    final svc = ref.read(immichServiceProvider);
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => _AlbumPickerDialog(
        albums: _albums,
        loading: _albumsLoading,
        error: _albumsError,
        initialSelected: config.albumIds,
        service: svc,
        onRetry: _loadMetadata,
      ),
    );
    if (selected == null || !mounted) return;
    final current = ref.read(hubConfigProvider).photoSources;
    _update(current.copyWith(
      albumEnabled: selected.isNotEmpty ? true : current.albumEnabled,
      albumIds: selected,
    ));
  }

  Future<void> _openPeoplePicker(PhotoSourcesConfig config) async {
    final svc = ref.read(immichServiceProvider);
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => _PeoplePickerDialog(
        people: _people,
        loading: _peopleLoading,
        error: _peopleError,
        initialSelected: config.personIds,
        service: svc,
        onRetry: _loadMetadata,
      ),
    );
    if (selected == null || !mounted) return;
    final current = ref.read(hubConfigProvider).photoSources;
    _update(current.copyWith(
      peopleEnabled: selected.isNotEmpty ? true : current.peopleEnabled,
      personIds: selected,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(hubConfigProvider.select((c) => c.photoSources));
    final svc = ref.watch(immichServiceProvider);
    final c = context.yahkColors;

    if (_lastPreviewConfig != config) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _lastPreviewConfig != config) {
          _schedulePreview(config);
        }
      });
    }

    final selectedAlbums = _albums
        .where((a) => config.albumIds.contains(a.id))
        .toList(growable: false);
    final selectedPeople = _people
        .where((p) => config.personIds.contains(p.id))
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'What do you want to see?',
          style: TextStyle(
            fontSize: YahkFont.titleLg,
            fontWeight: FontWeight.w600,
            color: c.text,
          ),
        ),
        const SizedBox(height: YahkSpacing.x1),
        Text(
          'Choose photo sources to rotate on your display',
          style: TextStyle(
            fontSize: YahkFont.body,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: YahkSpacing.x4),
        _LivePreviewCard(
          config: config,
          preview: _preview,
          loading: _previewLoading,
          error: _previewError,
          service: svc,
          onRefresh: () => _schedulePreview(config, immediate: true),
        ),
        const SizedBox(height: YahkSpacing.x4),
        LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= 520;
            final cards = [
              _OnThisDayCard(
                config: config,
                onToggleEnabled: (v) =>
                    _update(config.copyWith(memoriesEnabled: v)),
                onTogglePreferFaces: (v) =>
                    _update(config.copyWith(memoriesPreferFaces: v)),
              ),
              _AlbumsSourceCard(
                config: config,
                selectedAlbums: selectedAlbums,
                loading: _albumsLoading,
                error: _albumsError,
                service: svc,
                onToggleEnabled: (v) =>
                    _update(config.copyWith(albumEnabled: v)),
                onPick: () => _openAlbumPicker(config),
              ),
              _PeopleSourceCard(
                config: config,
                selectedPeople: selectedPeople,
                loading: _peopleLoading,
                error: _peopleError,
                service: svc,
                onToggleEnabled: (v) =>
                    _update(config.copyWith(peopleEnabled: v)),
                onPick: () => _openPeoplePicker(config),
              ),
              _VibeSourceCard(
                config: config,
                controller: _smartSearchController,
                onToggleEnabled: (v) =>
                    _update(config.copyWith(smartSearchEnabled: v)),
                onQueryChanged: _onSmartSearchChanged,
                onPickSuggestion: _applyVibeSuggestion,
              ),
            ];
            if (!twoColumns) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    if (i > 0) const SizedBox(height: YahkSpacing.x3),
                    cards[i],
                  ],
                ],
              );
            }
            return Column(
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cards[0]),
                      const SizedBox(width: YahkSpacing.x3),
                      Expanded(child: cards[1]),
                    ],
                  ),
                ),
                const SizedBox(height: YahkSpacing.x3),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: cards[2]),
                      const SizedBox(width: YahkSpacing.x3),
                      Expanded(child: cards[3]),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        if (config.activeSourceCount >= 2) ...[
          const SizedBox(height: YahkSpacing.x4),
          _MixBalanceCard(
            config: config,
            onUpdate: _update,
          ),
        ],
      ],
    );
  }
}

class _LivePreviewCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final ImmichPreviewResult preview;
  final bool loading;
  final String? error;
  final ImmichService service;
  final VoidCallback onRefresh;

  const _LivePreviewCard({
    required this.config,
    required this.preview,
    required this.loading,
    required this.error,
    required this.service,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final hasSources = config.activeSourceCount > 0;
    final countText = preview.totalCount > 0
        ? ' (${preview.totalCount} ${preview.totalCount == 1 ? 'photo' : 'photos'})'
        : '';

    return Container(
      padding: YahkSpacing.allX4,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.inkAt(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Previewing your rotation$countText',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: YahkFont.title,
                    fontWeight: FontWeight.w500,
                    color: c.text,
                  ),
                ),
              ),
              const SizedBox(width: YahkSpacing.x2),
              OutlinedButton.icon(
                onPressed: hasSources && !loading ? onRefresh : null,
                icon: Icon(
                  Icons.refresh,
                  size: 16,
                  color: hasSources ? c.text : c.textFaint,
                ),
                label: Text(
                  'Refresh',
                  style: TextStyle(
                    fontSize: YahkFont.caption,
                    color: hasSources ? c.text : c.textFaint,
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
          const SizedBox(height: YahkSpacing.x3),
          if (!hasSources)
            const _PreviewEmptyBanner(
              icon: Icons.photo_library_outlined,
              message: 'Pick at least one source below',
            )
          else if (loading && preview.items.isEmpty)
            SizedBox(
              height: 110,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: 5,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: YahkSpacing.x2),
                itemBuilder: (_, _) => Container(
                  width: 144,
                  decoration: BoxDecoration(
                    color: c.inkAt(0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
            )
          else if (error != null)
            _PreviewEmptyBanner(
              icon: Icons.error_outline,
              message: error!,
              isError: true,
            )
          else if (preview.items.isEmpty)
            const _PreviewEmptyBanner(
              icon: Icons.collections_outlined,
              message: 'No sample photos found for your current selection yet.',
            )
          else
            SizedBox(
              height: 112,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: preview.items.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: YahkSpacing.x2),
                itemBuilder: (context, index) => _PreviewThumbTile(
                  item: preview.items[index],
                  service: service,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PreviewEmptyBanner extends StatelessWidget {
  final IconData icon;
  final String message;
  final bool isError;

  const _PreviewEmptyBanner({
    required this.icon,
    required this.message,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final fg = isError ? c.danger : c.textMuted;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x4,
        vertical: YahkSpacing.x5,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.inkAt(0.08)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: YahkSpacing.x2),
          Flexible(
            child: Text(
              message,
              style: TextStyle(fontSize: YahkFont.body, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewThumbTile extends StatelessWidget {
  final ImmichPreviewItem item;
  final ImmichService service;

  const _PreviewThumbTile({
    required this.item,
    required this.service,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final canFetch = service.baseUrl.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 148,
        height: 112,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(
              color: c.surface,
              child: canFetch
                  ? Image.network(
                      service.assetThumbnailUrl(item.assetId),
                      headers: service.authHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.broken_image_outlined,
                        color: c.textFaint,
                      ),
                    )
                  : Icon(
                      Icons.photo_outlined,
                      color: c.textFaint,
                    ),
            ),
            Positioned(
              left: 6,
              right: 6,
              bottom: 6,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: YahkSpacing.x2,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.canvasAt(0.75),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    item.sourceLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: c.text,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceCardShell extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? badge;
  final bool enabled;
  final Color? activeBorderColor;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onTapCard;
  final Widget child;

  const _SourceCardShell({
    required this.icon,
    required this.title,
    this.badge,
    required this.enabled,
    this.activeBorderColor,
    required this.onToggle,
    this.onTapCard,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final borderColor =
        enabled ? (activeBorderColor ?? c.accent) : c.inkAt(0.12);

    return Material(
      color: c.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTapCard,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: YahkSpacing.allX4,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: borderColor,
              width: enabled ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 20,
                    color: enabled ? (activeBorderColor ?? c.accent) : c.textMuted,
                  ),
                  const SizedBox(width: YahkSpacing.x2),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: YahkFont.title,
                              fontWeight: FontWeight.w600,
                              color: enabled ? c.text : c.textSecondary,
                            ),
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: YahkSpacing.x1),
                          Text(
                            '· $badge',
                            style: TextStyle(
                              fontSize: YahkFont.body,
                              fontWeight: FontWeight.w500,
                              color: c.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Switch(
                    value: enabled,
                    onChanged: onToggle,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x2),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _OnThisDayCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<bool> onTogglePreferFaces;

  const _OnThisDayCard({
    required this.config,
    required this.onToggleEnabled,
    required this.onTogglePreferFaces,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return _SourceCardShell(
      icon: Icons.calendar_today_outlined,
      title: 'On This Day',
      enabled: config.memoriesEnabled,
      activeBorderColor: c.success,
      onToggle: onToggleEnabled,
      onTapCard: () => onToggleEnabled(!config.memoriesEnabled),
      child: config.memoriesEnabled
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FilterChip(
                  selected: config.memoriesPreferFaces,
                  label: const Text('Prefer faces'),
                  avatar: Icon(
                    Icons.face_outlined,
                    size: 16,
                    color: config.memoriesPreferFaces ? c.onAccent : c.textMuted,
                  ),
                  onSelected: onTogglePreferFaces,
                  selectedColor: c.accentFill,
                  checkmarkColor: c.onAccent,
                  labelStyle: TextStyle(
                    fontSize: YahkFont.caption,
                    color:
                        config.memoriesPreferFaces ? c.onAccent : c.textSecondary,
                  ),
                  side: BorderSide(color: c.inkAt(0.16)),
                ),
                const SizedBox(height: YahkSpacing.x1),
                Text(
                  'Unnamed faces count. If no faces are detected, all memories are eligible.',
                  style: TextStyle(
                    fontSize: YahkFont.caption,
                    color: c.textMuted,
                  ),
                ),
              ],
            )
          : Text(
              'Memories from this date in previous years',
              style: TextStyle(
                fontSize: YahkFont.caption,
                color: c.textMuted,
              ),
            ),
    );
  }
}

class _AlbumsSourceCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final List<ImmichAlbum> selectedAlbums;
  final bool loading;
  final String? error;
  final ImmichService service;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onPick;

  const _AlbumsSourceCard({
    required this.config,
    required this.selectedAlbums,
    required this.loading,
    required this.error,
    required this.service,
    required this.onToggleEnabled,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final count = config.albumIds.length;
    final names = selectedAlbums.map((a) => a.name).join(', ');

    return _SourceCardShell(
      icon: Icons.photo_album_outlined,
      title: 'Albums',
      badge: count > 0 ? '$count' : null,
      enabled: config.albumEnabled,
      activeBorderColor: c.accent,
      onToggle: onToggleEnabled,
      onTapCard: onPick,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (error != null)
            Text(
              error!,
              style: TextStyle(fontSize: YahkFont.caption, color: c.danger),
            )
          else if (selectedAlbums.isNotEmpty) ...[
            Row(
              children: [
                for (final album in selectedAlbums.take(3)) ...[
                  _AlbumCoverThumb(
                    album: album,
                    service: service,
                    size: 36,
                  ),
                  const SizedBox(width: YahkSpacing.x1),
                ],
                if (selectedAlbums.length > 3)
                  Text(
                    '+${selectedAlbums.length - 3}',
                    style: TextStyle(
                      fontSize: YahkFont.caption,
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: YahkSpacing.x2),
            Text(
              names,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: YahkFont.caption,
                color: c.textSecondary,
              ),
            ),
          ] else if (config.albumEnabled && count == 0)
            Text(
              'Pick at least one album',
              style: TextStyle(fontSize: YahkFont.caption, color: c.warning),
            )
          else
            Text(
              loading ? 'Loading albums…' : 'Curated albums from your library',
              style: TextStyle(fontSize: YahkFont.caption, color: c.textMuted),
            ),
          const SizedBox(height: YahkSpacing.x2),
          OutlinedButton.icon(
            onPressed: onPick,
            icon: Icon(Icons.grid_view_outlined, size: 15, color: c.text),
            label: Text(
              count > 0 ? 'Edit albums' : 'Choose albums',
              style: TextStyle(fontSize: YahkFont.caption, color: c.text),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: c.inkAt(0.18)),
              padding: const EdgeInsets.symmetric(
                horizontal: YahkSpacing.x3,
                vertical: YahkSpacing.x1,
              ),
              minimumSize: const Size(0, 32),
            ),
          ),
        ],
      ),
    );
  }
}

class _PeopleSourceCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final List<ImmichPerson> selectedPeople;
  final bool loading;
  final String? error;
  final ImmichService service;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback onPick;

  const _PeopleSourceCard({
    required this.config,
    required this.selectedPeople,
    required this.loading,
    required this.error,
    required this.service,
    required this.onToggleEnabled,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final count = config.personIds.length;
    final names = selectedPeople.map((p) => p.name).join(', ');

    return _SourceCardShell(
      icon: Icons.people_outline,
      title: 'People',
      badge: count > 0 ? '$count' : null,
      enabled: config.peopleEnabled,
      activeBorderColor: c.warning,
      onToggle: onToggleEnabled,
      onTapCard: onPick,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (error != null)
            Text(
              error!,
              style: TextStyle(fontSize: YahkFont.caption, color: c.danger),
            )
          else if (selectedPeople.isNotEmpty) ...[
            Row(
              children: [
                for (final person in selectedPeople.take(4)) ...[
                  _PersonFaceAvatar(
                    person: person,
                    service: service,
                    size: 36,
                  ),
                  const SizedBox(width: YahkSpacing.x1),
                ],
                if (selectedPeople.length > 4)
                  Text(
                    '+${selectedPeople.length - 4}',
                    style: TextStyle(
                      fontSize: YahkFont.caption,
                      color: c.textMuted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: YahkSpacing.x2),
            Text(
              names,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: YahkFont.caption,
                color: c.textSecondary,
              ),
            ),
          ] else if (config.peopleEnabled && count == 0)
            Text(
              'Pick at least one person',
              style: TextStyle(fontSize: YahkFont.caption, color: c.warning),
            )
          else
            Text(
              loading ? 'Loading people…' : 'Feature photos of favorite people',
              style: TextStyle(fontSize: YahkFont.caption, color: c.textMuted),
            ),
          const SizedBox(height: YahkSpacing.x2),
          OutlinedButton.icon(
            onPressed: onPick,
            icon: Icon(Icons.face_outlined, size: 15, color: c.text),
            label: Text(
              count > 0 ? 'Edit people' : 'Choose people',
              style: TextStyle(fontSize: YahkFont.caption, color: c.text),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: c.inkAt(0.18)),
              padding: const EdgeInsets.symmetric(
                horizontal: YahkSpacing.x3,
                vertical: YahkSpacing.x1,
              ),
              minimumSize: const Size(0, 32),
            ),
          ),
        ],
      ),
    );
  }
}

class _VibeSourceCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final TextEditingController controller;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onPickSuggestion;

  const _VibeSourceCard({
    required this.config,
    required this.controller,
    required this.onToggleEnabled,
    required this.onQueryChanged,
    required this.onPickSuggestion,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return _SourceCardShell(
      icon: Icons.auto_awesome_outlined,
      title: 'By Vibe / Scene',
      enabled: config.smartSearchEnabled,
      activeBorderColor: c.accentText,
      onToggle: onToggleEnabled,
      onTapCard: config.smartSearchEnabled
          ? null
          : () => onToggleEnabled(true),
      child: config.smartSearchEnabled
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    isDense: true,
                    hintText: 'e.g. beach, sunset, autumn leaves',
                  ),
                  onChanged: onQueryChanged,
                ),
                if (config.smartSearchQuery.isEmpty) ...[
                  const SizedBox(height: YahkSpacing.x1),
                  Text(
                    'Enter a visual concept or pick a suggestion below',
                    style: TextStyle(
                      fontSize: YahkFont.caption,
                      color: c.warning,
                    ),
                  ),
                ],
                const SizedBox(height: YahkSpacing.x2),
                Wrap(
                  spacing: YahkSpacing.x1,
                  runSpacing: YahkSpacing.x1,
                  children: _vibeSuggestions.map((term) {
                    final active =
                        config.smartSearchQuery.trim().toLowerCase() == term;
                    return ActionChip(
                      label: Text(
                        term,
                        style: TextStyle(
                          fontSize: YahkFont.caption,
                          color: active ? c.onAccent : c.textSecondary,
                        ),
                      ),
                      backgroundColor: active ? c.accentFill : c.surface,
                      side: BorderSide(color: c.inkAt(0.14)),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onPickSuggestion(term),
                    );
                  }).toList(),
                ),
              ],
            )
          : Text(
              'Search by mood or scene (e.g. beach, sunset)',
              style: TextStyle(
                fontSize: YahkFont.caption,
                color: c.textMuted,
              ),
            ),
    );
  }
}

class _MixBalanceCard extends StatelessWidget {
  final PhotoSourcesConfig config;
  final ValueChanged<PhotoSourcesConfig> onUpdate;

  const _MixBalanceCard({
    required this.config,
    required this.onUpdate,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final entries = <_MixEntry>[
      if (config.memoriesEnabled)
        _MixEntry(
          label: 'On This Day',
          weight: config.memoriesWeight,
          color: c.success,
          onChange: (w) => onUpdate(config.copyWith(memoriesWeight: w)),
        ),
      if (config.albumEnabled && config.albumIds.isNotEmpty)
        _MixEntry(
          label: 'Albums',
          weight: config.albumWeight,
          color: c.accent,
          onChange: (w) => onUpdate(config.copyWith(albumWeight: w)),
        ),
      if (config.peopleEnabled && config.personIds.isNotEmpty)
        _MixEntry(
          label: 'People',
          weight: config.peopleWeight,
          color: c.warning,
          onChange: (w) => onUpdate(config.copyWith(peopleWeight: w)),
        ),
      if (config.smartSearchEnabled && config.smartSearchQuery.isNotEmpty)
        _MixEntry(
          label: 'By Vibe',
          weight: config.smartSearchWeight,
          color: c.accentText,
          onChange: (w) => onUpdate(config.copyWith(smartSearchWeight: w)),
        ),
    ];

    final totalWeight =
        entries.fold<int>(0, (sum, e) => sum + (e.weight > 0 ? e.weight : 1));

    return Container(
      padding: YahkSpacing.allX4,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.inkAt(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Mix balance',
            style: TextStyle(
              fontSize: YahkFont.title,
              fontWeight: FontWeight.w600,
              color: c.text,
            ),
          ),
          const SizedBox(height: YahkSpacing.x3),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < entries.length; i++) ...[
                    if (i > 0) SizedBox(width: 2, child: ColoredBox(color: c.card)),
                    Expanded(
                      flex: entries[i].weight > 0 ? entries[i].weight : 1,
                      child: ColoredBox(color: entries[i].color),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: YahkSpacing.x3),
          LayoutBuilder(
            builder: (context, constraints) {
              Widget buildRow(_MixEntry e, {required bool expandLabel}) {
                final pct = ((e.weight / totalWeight) * 100).round();
                final labelWidget = Text(
                  '${e.label} · $pct%',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: YahkFont.body,
                    color: c.text,
                  ),
                );
                return Row(
                  mainAxisSize:
                      expandLabel ? MainAxisSize.max : MainAxisSize.min,
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: e.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: YahkSpacing.x2),
                    if (expandLabel)
                      Expanded(child: labelWidget)
                    else
                      labelWidget,
                    const SizedBox(width: YahkSpacing.x2),
                    _WeightStepButton(
                      icon: Icons.remove,
                      enabled: e.weight > 1,
                      onPressed: () => e.onChange(e.weight - 1),
                    ),
                    const SizedBox(width: YahkSpacing.x1),
                    _WeightStepButton(
                      icon: Icons.add,
                      enabled: e.weight < 5,
                      onPressed: () => e.onChange(e.weight + 1),
                    ),
                  ],
                );
              }

              if (constraints.maxWidth < 460) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < entries.length; i++) ...[
                      if (i > 0) const SizedBox(height: YahkSpacing.x2),
                      buildRow(entries[i], expandLabel: true),
                    ],
                  ],
                );
              }

              return Wrap(
                spacing: YahkSpacing.x5,
                runSpacing: YahkSpacing.x2,
                children: entries
                    .map((e) => buildRow(e, expandLabel: false))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: YahkSpacing.x2),
          Text(
            'Photos cycle through enabled sources proportionally.',
            style: TextStyle(
              fontSize: YahkFont.caption,
              color: c.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _MixEntry {
  final String label;
  final int weight;
  final Color color;
  final ValueChanged<int> onChange;

  const _MixEntry({
    required this.label,
    required this.weight,
    required this.color,
    required this.onChange,
  });
}

class _WeightStepButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;

  const _WeightStepButton({
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return InkWell(
      onTap: enabled ? onPressed : null,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.surface,
          border: Border.all(
            color: enabled ? c.inkAt(0.22) : c.inkAt(0.08),
          ),
        ),
        child: Icon(
          icon,
          size: 16,
          color: enabled ? c.text : c.textFaint,
        ),
      ),
    );
  }
}

class _AlbumCoverThumb extends StatelessWidget {
  final ImmichAlbum album;
  final ImmichService service;
  final double size;

  const _AlbumCoverThumb({
    required this.album,
    required this.service,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final thumbId = album.thumbnailAssetId;
    final canFetch =
        thumbId != null && thumbId.isNotEmpty && service.baseUrl.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: size,
        height: size,
        color: c.surface,
        child: canFetch
            ? Image.network(
                service.assetThumbnailUrl(thumbId),
                headers: service.authHeaders,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Icon(
                  Icons.photo_album_outlined,
                  size: size * 0.5,
                  color: c.textMuted,
                ),
              )
            : Icon(
                Icons.photo_album_outlined,
                size: size * 0.5,
                color: c.textMuted,
              ),
      ),
    );
  }
}

class _PersonFaceAvatar extends StatelessWidget {
  final ImmichPerson person;
  final ImmichService service;
  final double size;

  const _PersonFaceAvatar({
    required this.person,
    required this.service,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final initial =
        person.name.isNotEmpty ? person.name.substring(0, 1).toUpperCase() : '?';
    final hasThumb = person.thumbnailPath != null &&
        person.thumbnailPath!.isNotEmpty &&
        service.baseUrl.isNotEmpty;

    Widget fallback() => Container(
          width: size,
          height: size,
          color: c.surface,
          alignment: Alignment.center,
          child: Text(
            initial,
            style: TextStyle(
              fontSize: size * 0.42,
              fontWeight: FontWeight.w600,
              color: c.textSecondary,
            ),
          ),
        );

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: hasThumb
            ? Image.network(
                service.personThumbnailUrl(person.id),
                headers: service.authHeaders,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback(),
              )
            : fallback(),
      ),
    );
  }
}

class _AlbumPickerDialog extends StatefulWidget {
  final List<ImmichAlbum> albums;
  final bool loading;
  final String? error;
  final List<String> initialSelected;
  final ImmichService service;
  final VoidCallback onRetry;

  const _AlbumPickerDialog({
    required this.albums,
    required this.loading,
    required this.error,
    required this.initialSelected,
    required this.service,
    required this.onRetry,
  });

  @override
  State<_AlbumPickerDialog> createState() => _AlbumPickerDialogState();
}

class _AlbumPickerDialogState extends State<_AlbumPickerDialog> {
  late final Set<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.initialSelected);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final filtered = _query.isEmpty
        ? widget.albums
        : widget.albums
            .where((a) => a.name.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    return AlertDialog(
      backgroundColor: c.raised,
      title: Text('Choose albums', style: TextStyle(color: c.text)),
      content: SizedBox(
        width: 440,
        height: 400,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Filter albums…',
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: YahkSpacing.x3),
            Expanded(
              child: widget.loading
                  ? const Center(child: CircularProgressIndicator())
                  : widget.error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.danger),
                              ),
                              const SizedBox(height: YahkSpacing.x2),
                              OutlinedButton(
                                onPressed: () {
                                  widget.onRetry();
                                  Navigator.of(context).pop();
                                },
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Text(
                                widget.albums.isEmpty
                                    ? 'No albums found in Immich.'
                                    : 'No matching albums.',
                                style: TextStyle(color: c.textMuted),
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: c.inkAt(0.08)),
                              itemBuilder: (context, index) {
                                final album = filtered[index];
                                final checked = _selected.contains(album.id);
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: _AlbumCoverThumb(
                                    album: album,
                                    service: widget.service,
                                    size: 44,
                                  ),
                                  title: Text(
                                    album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: c.text),
                                  ),
                                  subtitle: Text(
                                    '${album.assetCount} ${album.assetCount == 1 ? 'photo' : 'photos'}',
                                    style: TextStyle(
                                      fontSize: YahkFont.caption,
                                      color: c.textMuted,
                                    ),
                                  ),
                                  trailing: Checkbox(
                                    value: checked,
                                    onChanged: (_) => _toggle(album.id),
                                  ),
                                  onTap: () => _toggle(album.id),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: Text('Done (${_selected.length})'),
        ),
      ],
    );
  }

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }
}

class _PeoplePickerDialog extends StatefulWidget {
  final List<ImmichPerson> people;
  final bool loading;
  final String? error;
  final List<String> initialSelected;
  final ImmichService service;
  final VoidCallback onRetry;

  const _PeoplePickerDialog({
    required this.people,
    required this.loading,
    required this.error,
    required this.initialSelected,
    required this.service,
    required this.onRetry,
  });

  @override
  State<_PeoplePickerDialog> createState() => _PeoplePickerDialogState();
}

class _PeoplePickerDialogState extends State<_PeoplePickerDialog> {
  late final Set<String> _selected;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _selected = Set<String>.from(widget.initialSelected);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final filtered = _query.isEmpty
        ? widget.people
        : widget.people
            .where((p) => p.name.toLowerCase().contains(_query.toLowerCase()))
            .toList();

    return AlertDialog(
      backgroundColor: c.raised,
      title: Text('Choose people', style: TextStyle(color: c.text)),
      content: SizedBox(
        width: 440,
        height: 400,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search, size: 18),
                hintText: 'Filter people…',
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: YahkSpacing.x3),
            Expanded(
              child: widget.loading
                  ? const Center(child: CircularProgressIndicator())
                  : widget.error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.danger),
                              ),
                              const SizedBox(height: YahkSpacing.x2),
                              OutlinedButton(
                                onPressed: () {
                                  widget.onRetry();
                                  Navigator.of(context).pop();
                                },
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : filtered.isEmpty
                          ? Center(
                              child: Text(
                                widget.people.isEmpty
                                    ? 'No named people found in Immich. Tag faces in Immich first.'
                                    : 'No matching people.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: c.textMuted),
                              ),
                            )
                          : ListView.separated(
                              itemCount: filtered.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: c.inkAt(0.08)),
                              itemBuilder: (context, index) {
                                final person = filtered[index];
                                final checked = _selected.contains(person.id);
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: _PersonFaceAvatar(
                                    person: person,
                                    service: widget.service,
                                    size: 40,
                                  ),
                                  title: Text(
                                    person.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: c.text),
                                  ),
                                  subtitle: Text(
                                    '${person.numberOfAssets} ${person.numberOfAssets == 1 ? 'photo' : 'photos'}',
                                    style: TextStyle(
                                      fontSize: YahkFont.caption,
                                      color: c.textMuted,
                                    ),
                                  ),
                                  trailing: Checkbox(
                                    value: checked,
                                    onChanged: (_) => _toggle(person.id),
                                  ),
                                  onTap: () => _toggle(person.id),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: Text('Done (${_selected.length})'),
        ),
      ],
    );
  }

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }
}
