import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app.dart' show kDialogBackground;
import '../../../app/media_tokens.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';
import '../../../services/toast_service.dart';
import '../../../widgets/glass_panel.dart';
import 'browse_tile.dart';

/// Full-screen browse overlay — search, kiosk discovery shelves ("For You"),
/// library tabs (Albums, Artists, Playlists, Tracks, Radio, Podcasts),
/// Favorites filter, and Artist → Album → Track / Playlist → Track drill-down.
class BrowseOverlay extends ConsumerStatefulWidget {
  final String? playerId;
  final VoidCallback onClose;

  const BrowseOverlay({
    super.key,
    required this.playerId,
    required this.onClose,
  });

  @override
  ConsumerState<BrowseOverlay> createState() => _BrowseOverlayState();
}

enum _Section { forYou, albums, artists, playlists, tracks, radio, podcasts }

enum _DrillKind { artistAlbums, albumTracks, playlistTracks }

class _DrillNode {
  final MaMediaItem parent;
  final _DrillKind kind;
  final Future<List<MaMediaItem>> future;

  const _DrillNode({
    required this.parent,
    required this.kind,
    required this.future,
  });
}

class _ForYouData {
  final List<MaMediaItem> recent;
  final List<MaMediaItem> favorites;

  const _ForYouData({required this.recent, required this.favorites});

  bool get isEmpty => recent.isEmpty && favorites.isEmpty;
}

class _BrowseOverlayState extends ConsumerState<BrowseOverlay> {
  _Section _section = _Section.albums;
  bool _favoritesOnly = false;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  Future<List<MaMediaItem>>? _libraryFuture;
  Future<_ForYouData>? _forYouFuture;
  Future<MaSearchResults>? _searchFuture;
  _Section? _libraryFor;
  final List<_DrillNode> _drillStack = [];

  @override
  void initState() {
    super.initState();
    _libraryFuture = _loadLibrary();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<List<MaMediaItem>> _loadLibrary() {
    _libraryFor = _section;
    final music = ref.read(musicAssistantServiceProvider);
    return music
        .getLibraryItems(
          _typeForApi(_section),
          limit: 80,
          favorite: _favoritesOnly,
        )
        .catchError((_) => <MaMediaItem>[]);
  }

  Future<_ForYouData> _loadForYou() async {
    final music = ref.read(musicAssistantServiceProvider);
    final results = await Future.wait([
      music.getRecentlyPlayed(limit: 15).catchError((_) => <MaMediaItem>[]),
      music
          .getLibraryItems('playlists', favorite: true, limit: 10)
          .catchError((_) => <MaMediaItem>[]),
      music
          .getLibraryItems('albums', favorite: true, limit: 10)
          .catchError((_) => <MaMediaItem>[]),
    ]);
    return _ForYouData(
      recent: results[0],
      favorites: [...results[1], ...results[2]],
    );
  }

  String _typeForApi(_Section s) {
    return switch (s) {
      _Section.forYou => 'albums',
      _Section.albums => 'albums',
      _Section.artists => 'artists',
      _Section.playlists => 'playlists',
      _Section.tracks => 'tracks',
      _Section.radio => 'radios',
      _Section.podcasts => 'podcasts',
    };
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _searchFuture = null;
      });
      return;
    }
    setState(() {
      _query = q;
      _drillStack.clear();
    });
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      final music = ref.read(musicAssistantServiceProvider);
      setState(() {
        _searchFuture = music.searchLibrary(q);
      });
    });
  }

  void _selectSection(_Section s) {
    if (_section == s && _drillStack.isEmpty) return;
    setState(() {
      _drillStack.clear();
      _section = s;
      if (s == _Section.forYou) {
        _forYouFuture = _loadForYou();
      } else {
        _libraryFuture = _loadLibrary();
      }
    });
  }

  void _toggleFavoritesOnly() {
    setState(() {
      _favoritesOnly = !_favoritesOnly;
      _drillStack.clear();
      if (_section != _Section.forYou) {
        _libraryFuture = _loadLibrary();
      }
    });
  }

  void _handleBack() {
    if (_drillStack.isNotEmpty) {
      setState(() => _drillStack.removeLast());
      return;
    }
    widget.onClose();
  }

  void _onTileTap(MaMediaItem item) {
    // Drill into containers (artists, albums, playlists) when they have an id
    // & provider; otherwise open the playback action sheet directly.
    if (item.itemId.isNotEmpty && item.provider.isNotEmpty) {
      final music = ref.read(musicAssistantServiceProvider);
      if (item.mediaType == 'artist') {
        setState(() {
          _drillStack.add(_DrillNode(
            parent: item,
            kind: _DrillKind.artistAlbums,
            future: music
                .getArtistAlbums(item.itemId, item.provider)
                .catchError((_) => <MaMediaItem>[]),
          ));
        });
        return;
      }
      if (item.mediaType == 'album') {
        setState(() {
          _drillStack.add(_DrillNode(
            parent: item,
            kind: _DrillKind.albumTracks,
            future: music
                .getAlbumTracks(item.itemId, item.provider)
                .catchError((_) => <MaMediaItem>[]),
          ));
        });
        return;
      }
      if (item.mediaType == 'playlist') {
        setState(() {
          _drillStack.add(_DrillNode(
            parent: item,
            kind: _DrillKind.playlistTracks,
            future: music
                .getPlaylistTracks(item.itemId, item.provider)
                .catchError((_) => <MaMediaItem>[]),
          ));
        });
        return;
      }
    }
    _showPlaySheet(item);
  }

  void _showPlaySheet(MaMediaItem item) {
    final id = widget.playerId;
    if (id == null) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kDialogBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: YahkSpacing.allX4,
              child: Text(
                item.name,
                style: const TextStyle(
                  fontSize: YahkFont.bodyLg,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(color: Colors.white12, height: 1),
            _ActionTile(
              icon: Icons.play_arrow,
              label: 'Play Now',
              onTap: () => _commitAction(item, 'play', popSheet: true),
            ),
            _ActionTile(
              icon: Icons.skip_next,
              label: 'Play Next',
              onTap: () => _commitAction(item, 'next', popSheet: true),
            ),
            _ActionTile(
              icon: Icons.add_to_queue,
              label: 'Add to Queue',
              onTap: () => _commitAction(item, 'add', popSheet: true),
            ),
            _ActionTile(
              icon: Icons.playlist_remove,
              label: 'Clear Queue & Play',
              onTap: () => _commitAction(item, 'replace', popSheet: true),
            ),
            const SizedBox(height: YahkSpacing.x2),
          ],
        ),
      ),
    );
  }

  void _commitAction(MaMediaItem item, String option, {required bool popSheet}) {
    final id = widget.playerId;
    if (id == null) return;
    if (popSheet) Navigator.of(context).pop();
    final music = ref.read(musicAssistantServiceProvider);
    music.playMedia(id, item, option: option);
    final label = switch (option) {
      'play' => 'Playing ${item.name}',
      'next' => 'Playing next: ${item.name}',
      'add' => 'Added to queue',
      'replace' => 'Playing ${item.name}',
      _ => 'Queued',
    };
    final icon = switch (option) {
      'next' => Icons.skip_next,
      'add' => Icons.add_to_queue,
      _ => Icons.play_arrow,
    };
    ref.read(toastProvider.notifier).show(label, icon: icon);
  }

  @override
  Widget build(BuildContext context) {
    final activeDrill = _drillStack.isNotEmpty ? _drillStack.last : null;
    return DecoratedBox(
      decoration: BoxDecoration(
        boxShadow: MediaShadows.popover,
        borderRadius: BorderRadius.circular(MediaRadii.shelf),
      ),
      child: GlassPanel(
        borderRadius: BorderRadius.circular(MediaRadii.shelf),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              YahkSpacing.x6, YahkSpacing.x5, YahkSpacing.x6, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(
                controller: _searchCtrl,
                onChanged: _onSearchChanged,
                onBack: _handleBack,
                backLabel: activeDrill != null ? 'Up' : 'Back',
              ),
              const SizedBox(height: YahkSpacing.x4),
              if (activeDrill != null)
                _DrillHeader(
                  parent: activeDrill.parent,
                  onPlayAll: widget.playerId == null
                      ? null
                      : () => _commitAction(
                            activeDrill.parent,
                            'replace',
                            popSheet: false,
                          ),
                  onMore: widget.playerId == null
                      ? null
                      : () => _showPlaySheet(activeDrill.parent),
                )
              else
                _SectionTabs(
                  active: _section,
                  onSelect: _query.isEmpty ? _selectSection : null,
                  searching: _query.isNotEmpty,
                  favoritesOnly: _favoritesOnly,
                  onToggleFavorites: _query.isEmpty && _section != _Section.forYou
                      ? _toggleFavoritesOnly
                      : null,
                ),
              const SizedBox(height: 18),
              Expanded(
                child: _buildBody(activeDrill),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(_DrillNode? activeDrill) {
    if (activeDrill != null) {
      return _DrillContent(
        node: activeDrill,
        onTileTap: _onTileTap,
      );
    }
    if (_query.isNotEmpty) {
      return _SearchResults(
        future: _searchFuture,
        onTileTap: _onTileTap,
      );
    }
    if (_section == _Section.forYou) {
      return _ForYouView(
        future: _forYouFuture,
        onTileTap: _onTileTap,
      );
    }
    return _LibraryGrid(
      section: _section,
      future: _libraryFuture,
      builtFor: _libraryFor,
      onTileTap: _onTileTap,
    );
  }
}

class _Header extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onBack;
  final String backLabel;

  const _Header({
    required this.controller,
    required this.onChanged,
    required this.onBack,
    this.backLabel = 'Back',
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: const Color.fromRGBO(255, 255, 255, 0.08),
              border: Border.all(
                color: const Color.fromRGBO(255, 255, 255, 0.12),
                width: 1,
              ),
              borderRadius: BorderRadius.circular(MediaRadii.pill),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.search,
                  size: YahkIcon.xs,
                  color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.tertiary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: controller,
                    onChanged: onChanged,
                    cursorColor: Colors.white,
                    style: const TextStyle(
                      fontSize: YahkFont.label,
                      color: Colors.white,
                    ),
                    decoration: const InputDecoration(
                      hintText: 'Search albums, artists, tracks…',
                      hintStyle: TextStyle(
                        fontSize: YahkFont.label,
                        color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.section),
                      ),
                      border: InputBorder.none,
                      isCollapsed: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 14),
        Material(
          color: const Color.fromRGBO(255, 255, 255, 0.08),
          borderRadius: BorderRadius.circular(MediaRadii.pill),
          child: InkWell(
            onTap: onBack,
            borderRadius: BorderRadius.circular(MediaRadii.pill),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.arrow_back, size: YahkIcon.xs, color: Colors.white),
                  const SizedBox(width: 6),
                  Text(
                    backLabel,
                    style: const TextStyle(
                      fontSize: YahkFont.caption,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DrillHeader extends StatelessWidget {
  final MaMediaItem parent;
  final VoidCallback? onPlayAll;
  final VoidCallback? onMore;

  const _DrillHeader({
    required this.parent,
    this.onPlayAll,
    this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                parent.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: YahkFont.bodyLg,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              if (parent.artist != null && parent.artist!.isNotEmpty)
                Text(
                  parent.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: YahkFont.caption,
                    color: Color.fromRGBO(
                        255, 255, 255, MediaTextOpacity.tertiary),
                  ),
                ),
            ],
          ),
        ),
        if (onPlayAll != null) ...[
          const SizedBox(width: YahkSpacing.x3),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(MediaRadii.pill),
            child: InkWell(
              onTap: onPlayAll,
              borderRadius: BorderRadius.circular(MediaRadii.pill),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_arrow, size: 16, color: Colors.black),
                    SizedBox(width: 4),
                    Text(
                      'Play All',
                      style: TextStyle(
                        fontSize: YahkFont.caption,
                        fontWeight: FontWeight.w700,
                        color: Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (onMore != null) ...[
          const SizedBox(width: YahkSpacing.x2),
          Material(
            color: const Color.fromRGBO(255, 255, 255, 0.08),
            borderRadius: BorderRadius.circular(MediaRadii.pill),
            child: InkWell(
              onTap: onMore,
              borderRadius: BorderRadius.circular(MediaRadii.pill),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.more_horiz, size: 18, color: Colors.white),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DrillContent extends StatelessWidget {
  final _DrillNode node;
  final ValueChanged<MaMediaItem> onTileTap;

  const _DrillContent({required this.node, required this.onTileTap});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MaMediaItem>>(
      future: node.future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: YahkSpacing.x6,
              height: YahkSpacing.x6,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
          );
        }
        final items = snap.data ?? const <MaMediaItem>[];
        if (items.isEmpty) {
          return const Center(
            child: Text(
              'No items found',
              style: TextStyle(
                fontSize: YahkFont.label,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.section),
              ),
            ),
          );
        }
        if (node.kind == _DrillKind.artistAlbums) {
          return _Grid(
            items: items,
            isCircle: false,
            scrollable: true,
            onTileTap: onTileTap,
          );
        }
        // Album or Playlist track list
        return ListView.separated(
          itemCount: items.length,
          separatorBuilder: (_, _) => const Divider(
            height: 1,
            thickness: 1,
            color: Color.fromRGBO(255, 255, 255, 0.06),
          ),
          itemBuilder: (_, i) {
            final item = items[i];
            final dur = item.duration;
            return InkWell(
              onTap: () => onTileTap(item),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.right,
                        style: MediaTextStyles.tabular(
                          YahkFont.caption,
                          color: const Color.fromRGBO(
                              255, 255, 255, MediaTextOpacity.section),
                        ),
                      ),
                    ),
                    const SizedBox(width: YahkSpacing.x4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: YahkFont.label,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          if (item.artist != null && item.artist!.isNotEmpty)
                            Text(
                              item.artist!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: YahkFont.caption,
                                color: Color.fromRGBO(
                                    255, 255, 255, MediaTextOpacity.tertiary),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (dur != null && dur.inSeconds > 0) ...[
                      const SizedBox(width: YahkSpacing.x3),
                      Text(
                        '${dur.inMinutes}:${(dur.inSeconds % 60).toString().padLeft(2, '0')}',
                        style: MediaTextStyles.tabular(
                          YahkFont.caption,
                          color: const Color.fromRGBO(
                              255, 255, 255, MediaTextOpacity.section),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ForYouView extends StatelessWidget {
  final Future<_ForYouData>? future;
  final ValueChanged<MaMediaItem> onTileTap;

  const _ForYouView({required this.future, required this.onTileTap});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ForYouData>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: YahkSpacing.x6,
              height: YahkSpacing.x6,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
          );
        }
        final data = snap.data;
        if (data == null || data.isEmpty) {
          return const Center(
            child: Text(
              'Nothing here yet — play or favorite something to populate For You',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: YahkFont.label,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.section),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (data.recent.isNotEmpty)
                _SearchSection(
                  label: 'Recently Played',
                  items: data.recent,
                  isCircle: false,
                  onTileTap: onTileTap,
                ),
              if (data.favorites.isNotEmpty)
                _SearchSection(
                  label: 'Favorites',
                  items: data.favorites,
                  isCircle: false,
                  onTileTap: onTileTap,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SectionTabs extends StatelessWidget {
  final _Section active;
  final ValueChanged<_Section>? onSelect;
  final bool searching;
  final bool favoritesOnly;
  final VoidCallback? onToggleFavorites;

  const _SectionTabs({
    required this.active,
    required this.onSelect,
    required this.searching,
    required this.favoritesOnly,
    required this.onToggleFavorites,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final s in _Section.values) ...[
            _Tab(
              label: switch (s) {
                _Section.forYou => 'For You',
                _Section.albums => 'Albums',
                _Section.artists => 'Artists',
                _Section.playlists => 'Playlists',
                _Section.tracks => 'Tracks',
                _Section.radio => 'Radio',
                _Section.podcasts => 'Podcasts',
              },
              icon: switch (s) {
                _Section.forYou => Icons.auto_awesome,
                _Section.albums => Icons.album,
                _Section.artists => Icons.person,
                _Section.playlists => Icons.queue_music,
                _Section.tracks => Icons.music_note,
                _Section.radio => Icons.radio,
                _Section.podcasts => Icons.podcasts,
              },
              active: !searching && active == s,
              disabled: searching,
              onTap: onSelect == null ? null : () => onSelect!(s),
            ),
            const SizedBox(width: YahkSpacing.x2),
          ],
          if (onToggleFavorites != null) ...[
            const SizedBox(width: YahkSpacing.x2),
            _Tab(
              label: 'Favorites',
              icon: favoritesOnly ? Icons.favorite : Icons.favorite_border,
              active: favoritesOnly,
              disabled: false,
              onTap: onToggleFavorites,
            ),
          ],
          if (searching) ...[
            const SizedBox(width: YahkSpacing.x3),
            const Text(
              'Search results',
              style: TextStyle(
                fontSize: YahkFont.caption,
                fontWeight: FontWeight.w600,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.tertiary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool active;
  final bool disabled;
  final VoidCallback? onTap;

  const _Tab({
    required this.label,
    required this.icon,
    required this.active,
    required this.disabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = disabled
        ? const Color.fromRGBO(255, 255, 255, 0.30)
        : (active
            ? Colors.white
            : const Color.fromRGBO(255, 255, 255, MediaTextOpacity.eyebrow));
    return Material(
      color: active
          ? const Color.fromRGBO(255, 255, 255, 0.16)
          : const Color.fromRGBO(255, 255, 255, 0.04),
      borderRadius: BorderRadius.circular(MediaRadii.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MediaRadii.pill),
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: YahkSpacing.x3, vertical: 6),
          decoration: BoxDecoration(
            border: Border.all(
              color: active
                  ? const Color.fromRGBO(255, 255, 255, 0.20)
                  : const Color.fromRGBO(255, 255, 255, 0.06),
              width: 1,
            ),
            borderRadius: BorderRadius.circular(MediaRadii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: YahkIcon.xs, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: YahkFont.caption,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LibraryGrid extends StatelessWidget {
  final _Section section;
  final Future<List<MaMediaItem>>? future;
  final _Section? builtFor;
  final ValueChanged<MaMediaItem> onTileTap;

  const _LibraryGrid({
    required this.section,
    required this.future,
    required this.builtFor,
    required this.onTileTap,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MaMediaItem>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done ||
            builtFor != section) {
          return const Center(
            child: SizedBox(
              width: YahkSpacing.x6,
              height: YahkSpacing.x6,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
          );
        }
        final items = snap.data ?? const <MaMediaItem>[];
        if (items.isEmpty) {
          return Center(
            child: Text(
              'No ${_typeLabel(section)} in library',
              style: const TextStyle(
                fontSize: YahkFont.label,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.section),
              ),
            ),
          );
        }
        return _Grid(
          items: items,
          isCircle: section == _Section.artists,
          scrollable: true,
          onTileTap: onTileTap,
        );
      },
    );
  }

  static String _typeLabel(_Section s) => switch (s) {
        _Section.forYou => 'items',
        _Section.albums => 'albums',
        _Section.artists => 'artists',
        _Section.playlists => 'playlists',
        _Section.tracks => 'tracks',
        _Section.radio => 'radio stations',
        _Section.podcasts => 'podcasts',
      };
}

class _SearchResults extends StatelessWidget {
  final Future<MaSearchResults>? future;
  final ValueChanged<MaMediaItem> onTileTap;

  const _SearchResults({required this.future, required this.onTileTap});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<MaSearchResults>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: YahkSpacing.x6,
              height: YahkSpacing.x6,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            ),
          );
        }
        final r = snap.data;
        if (r == null || r.isEmpty) {
          return const Center(
            child: Text(
              'No results',
              style: TextStyle(
                fontSize: YahkFont.label,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.section),
              ),
            ),
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (r.tracks.isNotEmpty)
                _SearchSection(
                  label: 'Tracks',
                  items: r.tracks,
                  isCircle: false,
                  onTileTap: onTileTap,
                ),
              if (r.albums.isNotEmpty)
                _SearchSection(
                  label: 'Albums',
                  items: r.albums,
                  isCircle: false,
                  onTileTap: onTileTap,
                ),
              if (r.artists.isNotEmpty)
                _SearchSection(
                  label: 'Artists',
                  items: r.artists,
                  isCircle: true,
                  onTileTap: onTileTap,
                ),
              if (r.playlists.isNotEmpty)
                _SearchSection(
                  label: 'Playlists',
                  items: r.playlists,
                  isCircle: false,
                  onTileTap: onTileTap,
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SearchSection extends StatelessWidget {
  final String label;
  final List<MaMediaItem> items;
  final bool isCircle;
  final ValueChanged<MaMediaItem> onTileTap;

  const _SearchSection({
    required this.label,
    required this.items,
    required this.isCircle,
    required this.onTileTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '${label.toUpperCase()} · ${items.length}',
              style: const TextStyle(
                fontSize: YahkFont.caption,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
                color: Color.fromRGBO(255, 255, 255, MediaTextOpacity.eyebrow),
              ),
            ),
          ),
          _Grid(items: items, isCircle: isCircle, onTileTap: onTileTap),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  final List<MaMediaItem> items;
  final bool isCircle;
  final bool scrollable;
  final ValueChanged<MaMediaItem> onTileTap;

  const _Grid({
    required this.items,
    required this.isCircle,
    this.scrollable = false,
    required this.onTileTap,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      // The tile's two text lines take a fixed height out of a box whose
      // height scales with its width, so a tile narrower than this clips
      // them. Drop columns on a narrow canvas instead of shrinking tiles.
      final minTile = isCircle ? 135.0 : 180.0;
      final fit = ((constraints.maxWidth + YahkSpacing.x4) /
              (minTile + YahkSpacing.x4))
          .floor();
      final cols = fit.clamp(2, isCircle ? 7 : 5);
      return GridView.builder(
        shrinkWrap: !scrollable,
        physics: scrollable
            ? const AlwaysScrollableScrollPhysics()
            : const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: YahkSpacing.x4,
          mainAxisSpacing: 18,
          childAspectRatio: isCircle ? 0.75 : 0.78,
        ),
        itemCount: items.length,
        itemBuilder: (_, i) => BrowseTile(
          item: items[i],
          isCircle: isCircle,
          onTap: () => onTileTap(items[i]),
        ),
      );
    });
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionTile(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: Colors.white),
      title: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: YahkFont.body),
      ),
      onTap: onTap,
    );
  }
}
