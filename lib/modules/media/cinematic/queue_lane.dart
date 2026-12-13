import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';

/// Reactive vertical "Up Next" queue list inside the expanded bottom shelf.
///
/// Subscribes to `queue_items_updated` and refetches when the active player
/// or current track changes. Keeps the previous list visible while refreshing
/// so track transitions don't flash a spinner.
class QueueLane extends ConsumerStatefulWidget {
  final String playerId;
  final String? currentQueueItemId;

  const QueueLane({
    super.key,
    required this.playerId,
    this.currentQueueItemId,
  });

  @override
  ConsumerState<QueueLane> createState() => _QueueLaneState();
}

class _QueueLaneState extends ConsumerState<QueueLane> {
  List<MaQueueItem>? _items;
  bool _loading = true;
  Object? _error;
  int _fetchGeneration = 0;
  StreamSubscription<String>? _queueUpdatedSub;

  @override
  void initState() {
    super.initState();
    _subscribe();
    _load(showSpinner: true);
  }

  @override
  void didUpdateWidget(covariant QueueLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playerId != oldWidget.playerId) {
      _items = null;
      _load(showSpinner: true);
    } else if (widget.currentQueueItemId != oldWidget.currentQueueItemId) {
      _load(showSpinner: false);
    }
  }

  @override
  void dispose() {
    _queueUpdatedSub?.cancel();
    super.dispose();
  }

  void _subscribe() {
    final music = ref.read(musicAssistantServiceProvider);
    _queueUpdatedSub?.cancel();
    _queueUpdatedSub = music.queueItemsUpdatedStream.listen((queueId) {
      if (queueId == music.queueIdFor(widget.playerId)) {
        _load(showSpinner: false);
      }
    });
  }

  Future<void> _load({required bool showSpinner}) async {
    final gen = ++_fetchGeneration;
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final music = ref.read(musicAssistantServiceProvider);
      final items = await music.getQueueItems(widget.playerId, limit: 50);
      if (!mounted || gen != _fetchGeneration) return;
      setState(() {
        _items = items;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _fetchGeneration) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  void _playItem(MaQueueItem item) {
    if (item.queueItemId.isEmpty) return;
    ref.read(musicAssistantServiceProvider).playQueueItem(
          widget.playerId,
          item.queueItemId,
        );
  }

  void _removeItem(MaQueueItem item) {
    if (item.queueItemId.isEmpty) return;
    ref.read(musicAssistantServiceProvider).removeQueueItem(
          widget.playerId,
          item.queueItemId,
        );
    setState(() {
      _items = _items
          ?.where((it) => it.queueItemId != item.queueItemId)
          .toList();
    });
  }

  void _clearQueue() {
    ref.read(musicAssistantServiceProvider).clearQueue(widget.playerId);
    setState(() {
      _items = const [];
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final upcoming = _upcomingFromQueue(_items ?? const []);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxHeight < 40) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              count: upcoming.length,
              onClear: upcoming.isNotEmpty ? _clearQueue : null,
            ),
            const SizedBox(height: YahkSpacing.x2),
            Expanded(
              child: _buildBody(c, upcoming),
            ),
          ],
        );
      },
    );
  }

  Widget _buildBody(YahkColors c, List<MaQueueItem> upcoming) {
    if (_loading && _items == null) {
      return Center(
        child: SizedBox(
          height: 18,
          width: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            color: c.textMuted,
          ),
        ),
      );
    }
    if (_error != null && _items == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Could not load queue',
              style: TextStyle(fontSize: YahkFont.caption, color: c.textMuted),
            ),
            const SizedBox(height: YahkSpacing.x2),
            TextButton(
              onPressed: () => _load(showSpinner: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (upcoming.isEmpty) {
      return Center(
        child: Text(
          'Nothing queued',
          style: TextStyle(
            fontSize: YahkFont.caption,
            color: c.textMuted,
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: upcoming.length,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        thickness: 1,
        color: c.inkAt(0.05),
      ),
      itemBuilder: (_, i) {
        final item = upcoming[i];
        return _QueueRow(
          item: item,
          onTap: () => _playItem(item),
          onRemove: item.queueItemId.isNotEmpty ? () => _removeItem(item) : null,
        );
      },
    );
  }

  /// Drop the currently-playing item and everything before it so the lane
  /// shows only upcoming tracks.
  List<MaQueueItem> _upcomingFromQueue(List<MaQueueItem> items) {
    if (items.isEmpty) return const [];
    final currentId = widget.currentQueueItemId;
    if (currentId != null) {
      final idx = items.indexWhere((it) => it.queueItemId == currentId);
      if (idx >= 0) return items.skip(idx + 1).toList();
    }
    return items.skip(1).toList();
  }
}

class _Header extends StatelessWidget {
  final int count;
  final VoidCallback? onClear;

  const _Header({required this.count, this.onClear});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Row(
      children: [
        Text(
          count > 0 ? 'UP NEXT · $count' : 'UP NEXT',
          style: TextStyle(
            fontSize: YahkFont.caption,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: c.textMuted,
          ),
        ),
        const Spacer(),
        if (onClear != null)
          InkWell(
            onTap: onClear,
            borderRadius: BorderRadius.circular(MediaRadii.pill),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              child: Text(
                'Clear',
                style: TextStyle(
                  fontSize: YahkFont.caption,
                  fontWeight: FontWeight.w600,
                  color: c.textMuted,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _QueueRow extends StatelessWidget {
  final MaQueueItem item;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  const _QueueRow({
    required this.item,
    required this.onTap,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(MediaRadii.smallArt),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x2),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.inkAt(0.05),
                borderRadius: BorderRadius.circular(MediaRadii.smallArt),
              ),
              clipBehavior: Clip.antiAlias,
              child: item.imageUrl == null
                  ? Center(
                      child: Icon(
                        Icons.music_note,
                        size: YahkIcon.xs,
                        color: c.textMuted,
                      ),
                    )
                  : Image.network(
                      item.imageUrl!,
                      fit: BoxFit.cover,
                      cacheWidth: 96,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.broken_image,
                        size: YahkIcon.xs,
                        color: c.textMuted,
                      ),
                    ),
            ),
            const SizedBox(width: YahkSpacing.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: YahkFont.label,
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    item.artist,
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
            if (item.duration.inSeconds > 0) ...[
              const SizedBox(width: YahkSpacing.x3),
              Text(
                _formatQueueDuration(item.duration),
                style: MediaTextStyles.tabular(
                  YahkFont.caption,
                  color: c.textMuted,
                ),
              ),
            ],
            if (onRemove != null) ...[
              const SizedBox(width: YahkSpacing.x1),
              InkResponse(
                onTap: onRemove,
                radius: 18,
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Icon(
                    Icons.close,
                    size: 16,
                    color: c.textMuted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _formatQueueDuration(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
