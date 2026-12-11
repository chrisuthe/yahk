import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';
import '../../../services/toast_service.dart';

/// Kiosk Quick-Start canvas shown in the hero region when connected to
/// Music Assistant and the active player has no current track.
///
/// Surfaces 1-tap Recently Played and Favorites shelves plus a prominent
/// Browse Library button so someone walking by can start music immediately
/// instead of facing an empty screen. Follows the active YAHK theme.
class IdleQuickStart extends ConsumerStatefulWidget {
  final String? playerId;
  final String? playerName;
  final VoidCallback onOpenBrowse;

  const IdleQuickStart({
    super.key,
    required this.playerId,
    this.playerName,
    required this.onOpenBrowse,
  });

  @override
  ConsumerState<IdleQuickStart> createState() => _IdleQuickStartState();
}

class _IdleQuickStartState extends ConsumerState<IdleQuickStart> {
  List<MaMediaItem> _recent = const [];
  List<MaMediaItem> _favorites = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final music = ref.read(musicAssistantServiceProvider);
    final results = await Future.wait([
      music.getRecentlyPlayed(limit: 12).catchError((_) => <MaMediaItem>[]),
      music
          .getLibraryItems('playlists', favorite: true, limit: 12)
          .catchError((_) => <MaMediaItem>[]),
      music
          .getLibraryItems('albums', favorite: true, limit: 12)
          .catchError((_) => <MaMediaItem>[]),
    ]);
    if (!mounted) return;
    final favs = <MaMediaItem>[...results[1], ...results[2]];
    setState(() {
      _recent = results[0];
      _favorites = favs.take(12).toList();
      _loading = false;
    });
  }

  void _quickPlay(MaMediaItem item) {
    final id = widget.playerId;
    if (id == null) return;
    ref.read(musicAssistantServiceProvider).playMedia(id, item, option: 'play');
    ref
        .read(toastProvider.notifier)
        .show('Playing ${item.name}', icon: Icons.play_arrow);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final subtitle = widget.playerName != null && widget.playerName!.isNotEmpty
        ? 'Tap anything to play on ${widget.playerName}'
        : 'Pick something to start listening';

    if (_loading) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: c.textMuted,
          ),
        ),
      );
    }

    if (_recent.isEmpty && _favorites.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.library_music_outlined,
                size: 56,
                color: c.textMuted,
              ),
              const SizedBox(height: YahkSpacing.x4),
              Text(
                'Ready to play',
                style: TextStyle(
                  fontSize: YahkFont.title,
                  fontWeight: FontWeight.w700,
                  color: c.text,
                ),
              ),
              const SizedBox(height: YahkSpacing.x2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: YahkFont.label,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: YahkSpacing.x5),
              _BrowseButton(onTap: widget.onOpenBrowse),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x8,
        vertical: YahkSpacing.x2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Quick Play',
                      style: TextStyle(
                        fontSize: YahkFont.title,
                        fontWeight: FontWeight.w700,
                        color: c.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: YahkFont.caption,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: YahkSpacing.x4),
              _BrowseButton(onTap: widget.onOpenBrowse),
            ],
          ),
          if (_recent.isNotEmpty) ...[
            const SizedBox(height: YahkSpacing.x5),
            _QuickShelf(
              label: 'RECENTLY PLAYED',
              items: _recent,
              onTap: _quickPlay,
            ),
          ],
          if (_favorites.isNotEmpty) ...[
            const SizedBox(height: YahkSpacing.x5),
            _QuickShelf(
              label: 'FAVORITES',
              items: _favorites,
              onTap: _quickPlay,
            ),
          ],
        ],
      ),
    );
  }
}

class _BrowseButton extends StatelessWidget {
  final VoidCallback onTap;
  const _BrowseButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Material(
      color: c.ink,
      borderRadius: BorderRadius.circular(MediaRadii.pill),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MediaRadii.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: YahkSpacing.x5,
            vertical: YahkSpacing.x3,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: YahkIcon.xs, color: c.canvas),
              const SizedBox(width: YahkSpacing.x2),
              Text(
                'Browse Library',
                style: TextStyle(
                  fontSize: YahkFont.label,
                  fontWeight: FontWeight.w600,
                  color: c.canvas,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickShelf extends StatelessWidget {
  final String label;
  final List<MaMediaItem> items;
  final ValueChanged<MaMediaItem> onTap;

  const _QuickShelf({
    required this.label,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: YahkFont.caption,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: YahkSpacing.x3),
        SizedBox(
          height: 184,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: YahkSpacing.x3),
            itemBuilder: (_, i) => _QuickCard(
              item: items[i],
              onTap: () => onTap(items[i]),
            ),
          ),
        ),
      ],
    );
  }
}

class _QuickCard extends StatelessWidget {
  final MaMediaItem item;
  final VoidCallback onTap;

  const _QuickCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(MediaRadii.smallArt),
      child: SizedBox(
        width: 136,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 136,
              height: 136,
              decoration: BoxDecoration(
                color: c.inkAt(0.06),
                borderRadius: BorderRadius.circular(MediaRadii.smallArt),
                border: Border.all(color: c.inkAt(0.10), width: 1),
              ),
              clipBehavior: Clip.antiAlias,
              child: item.imageUrl == null
                  ? Center(
                      child: Icon(
                        Icons.music_note,
                        size: YahkIcon.lg,
                        color: c.textMuted,
                      ),
                    )
                  : Image.network(
                      item.imageUrl!,
                      fit: BoxFit.cover,
                      cacheWidth: 272,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(
                          Icons.music_note,
                          size: YahkIcon.lg,
                          color: c.textMuted,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: YahkSpacing.x2),
            Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: YahkFont.caption,
                fontWeight: FontWeight.w600,
                color: c.text,
              ),
            ),
            if (item.artist != null && item.artist!.isNotEmpty)
              Text(
                item.artist!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: YahkFont.caption,
                  color: c.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
