import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import '../../../widgets/glass_panel.dart';

/// Compact transport bar shown at the bottom while the BrowseOverlay
/// is open. 72 px tall, glass token with rounded-14 corners. Tapping
/// the art or track title calls [onExpand] to close the overlay and
/// return to the regular cinematic stage.
class MiniBar extends StatelessWidget {
  final MusicPlayerState state;
  final VoidCallback onExpand;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onPlayersTap;

  const MiniBar({
    super.key,
    required this.state,
    required this.onExpand,
    this.onPlayPause,
    this.onNext,
    this.onPrev,
    this.onPlayersTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final track = state.currentTrack;
    return DecoratedBox(
      decoration: BoxDecoration(
        boxShadow: MediaShadows.miniBar,
        borderRadius: BorderRadius.circular(MediaRadii.miniBar),
      ),
      child: GlassPanel(
        fill: c.glassFill,
        borderColor: c.glassBorder,
        borderRadius: BorderRadius.circular(MediaRadii.miniBar),
        child: SizedBox(
          height: 72,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: onExpand,
                    borderRadius: BorderRadius.circular(MediaRadii.smallArt),
                    child: Row(
                      children: [
                        _Art(track: track),
                        const SizedBox(width: YahkSpacing.x3),
                        Expanded(
                          child: _LiveTitleAndProgress(state: state),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: YahkSpacing.x4),
                _Controls(
                  isPlaying: state.isPlaying,
                  onPlayPause: onPlayPause,
                  onNext: onNext,
                  onPrev: onPrev,
                ),
                const SizedBox(width: YahkSpacing.x3),
                Container(
                  width: 1,
                  height: 20,
                  color: c.inkAt(0.15),
                ),
                const SizedBox(width: YahkSpacing.x3),
                IconButton(
                  icon: Icon(Icons.speaker_group, size: YahkIcon.sm, color: c.text),
                  onPressed: onPlayersTap,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Art extends StatelessWidget {
  final MusicTrack? track;

  const _Art({required this.track});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Container(
      width: YahkSpacing.x12,
      height: YahkSpacing.x12,
      decoration: BoxDecoration(
        color: c.inkAt(0.04),
        borderRadius: BorderRadius.circular(MediaRadii.smallArt),
      ),
      clipBehavior: Clip.antiAlias,
      child: track?.imageUrl == null
          ? Center(
              child: Icon(
                Icons.music_note,
                size: YahkIcon.sm,
                color: c.textMuted,
              ),
            )
          : Image.network(
              track!.imageUrl!,
              fit: BoxFit.cover,
              cacheWidth: 96,
              errorBuilder: (_, _, _) => Icon(
                Icons.broken_image,
                size: YahkIcon.sm,
                color: c.textMuted,
              ),
            ),
    );
  }
}

class _LiveTitleAndProgress extends StatefulWidget {
  final MusicPlayerState state;

  const _LiveTitleAndProgress({required this.state});

  @override
  State<_LiveTitleAndProgress> createState() => _LiveTitleAndProgressState();
}

class _LiveTitleAndProgressState extends State<_LiveTitleAndProgress> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant _LiveTitleAndProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  void _syncTicker() {
    if (widget.state.isPlaying && _ticker == null) {
      _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
    } else if (!widget.state.isPlaying && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.state.currentTrack;
    final duration = track?.duration ?? Duration.zero;
    final pos = widget.state.correctedPosition();
    final progress = duration.inMilliseconds > 0
        ? (pos.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;
    return _TitleAndProgress(track: track, progress: progress);
  }
}

class _TitleAndProgress extends StatelessWidget {
  final MusicTrack? track;
  final double progress;

  const _TitleAndProgress({required this.track, required this.progress});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          track?.title ?? 'Nothing playing',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: YahkFont.label,
            fontWeight: FontWeight.w600,
            color: c.text,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          track?.artist ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: YahkFont.caption,
            fontWeight: FontWeight.w400,
            color: c.textMuted,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 3,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: c.inkAt(0.15),
                  borderRadius: BorderRadius.circular(MediaRadii.progress),
                ),
              ),
              FractionallySizedBox(
                widthFactor: progress,
                child: Container(
                  decoration: BoxDecoration(
                    color: c.ink,
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  final bool isPlaying;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;

  const _Controls({
    required this.isPlaying,
    this.onPlayPause,
    this.onNext,
    this.onPrev,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          icon: Icon(Icons.skip_previous, size: YahkIcon.sm, color: c.text),
          onPressed: onPrev,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: YahkSpacing.x10, minHeight: YahkSpacing.x10),
          padding: EdgeInsets.zero,
        ),
        Material(
          color: c.ink,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPlayPause,
            child: Ink(
              width: YahkSpacing.x10,
              height: YahkSpacing.x10,
              decoration: BoxDecoration(
                color: c.ink,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isPlaying ? Icons.pause : Icons.play_arrow,
                size: YahkIcon.sm,
                color: c.canvas,
              ),
            ),
          ),
        ),
        IconButton(
          icon: Icon(Icons.skip_next, size: YahkIcon.sm, color: c.text),
          onPressed: onNext,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: YahkSpacing.x10, minHeight: YahkSpacing.x10),
          padding: EdgeInsets.zero,
        ),
      ],
    );
  }
}
