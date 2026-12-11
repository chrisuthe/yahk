import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import 'drawer_state.dart';

/// Transport controls row inside the bottom shelf.
///
/// Layout (left-to-right):
///   - flex-1 progress bar + tabular time labels
///   - controls cluster: heart · shuffle · prev · play(56) · next ·
///     repeat · lyrics · 1 px divider · volume icon · 100×3 volume bar
///
/// Every icon button is 44×44 minimum (per the design's CIconBtn). The
/// play/pause is 56×56 with its own drop shadow.
///
/// Below [_compactBelow] the cluster would squeeze the progress bar to
/// nothing, so the bar takes the full width on its own line and the times
/// sit beside the controls. That fits the same height as the single row, so
/// the drawer detents hold on a portrait canvas.
class TransportRow extends StatelessWidget {
  /// Controls cluster (~650) plus a progress bar still worth reading.
  static const double _compactBelow = 900;

  final MusicPlayerState state;
  final DrawerMetrics metrics;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onShuffle;
  final VoidCallback? onRepeatCycle;
  final ValueChanged<double>? onVolumeChanged;
  final VoidCallback? onMuteToggle;
  final ValueChanged<Duration>? onSeek;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onToggleDrawer;

  const TransportRow({
    super.key,
    required this.state,
    required this.metrics,
    this.onPlayPause,
    this.onNext,
    this.onPrev,
    this.onShuffle,
    this.onRepeatCycle,
    this.onVolumeChanged,
    this.onMuteToggle,
    this.onSeek,
    this.onToggleFavorite,
    this.onToggleDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final duration = track?.duration ?? Duration.zero;
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < _compactBelow;
      final controls = _Controls(
        state: state,
        compact: compact,
        drawerOpen: metrics.queueVisible,
        onPlayPause: onPlayPause,
        onNext: onNext,
        onPrev: onPrev,
        onShuffle: onShuffle,
        onRepeatCycle: onRepeatCycle,
        onVolumeChanged: onVolumeChanged,
        onMuteToggle: onMuteToggle,
        onToggleFavorite: onToggleFavorite,
        onToggleDrawer: onToggleDrawer,
      );
      if (compact) {
        return _LiveProgressAndTimes(
          state: state,
          duration: duration,
          onSeek: onSeek,
          controls: controls,
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: _LiveProgressAndTimes(
              state: state,
              duration: duration,
              onSeek: onSeek,
            ),
          ),
          const SizedBox(width: 18),
          controls,
        ],
      );
    });
  }
}

/// Progress bar + time labels with client-side ticking.
///
/// MA emits position only on state changes / seeks (not every tick).
/// To keep the bar moving smoothly, we recompute the corrected
/// position from `state.position + (now - state.positionAsOf)` every
/// 250 ms while playing. Isolated to this small widget so the rest of
/// the transport row doesn't rebuild four times a second.
class _LiveProgressAndTimes extends StatefulWidget {
  final MusicPlayerState state;
  final Duration duration;
  final ValueChanged<Duration>? onSeek;

  /// Compact layout only: the cluster to seat under the bar, beside the times.
  final Widget? controls;

  const _LiveProgressAndTimes({
    required this.state,
    required this.duration,
    this.onSeek,
    this.controls,
  });

  @override
  State<_LiveProgressAndTimes> createState() => _LiveProgressAndTimesState();
}

class _LiveProgressAndTimesState extends State<_LiveProgressAndTimes> {
  Timer? _ticker;
  double? _scrubProgress;

  @override
  void initState() {
    super.initState();
    _maybeStartTicker();
  }

  @override
  void didUpdateWidget(covariant _LiveProgressAndTimes old) {
    super.didUpdateWidget(old);
    _maybeStartTicker();
  }

  void _maybeStartTicker() {
    final shouldRun = widget.state.isPlaying;
    if (shouldRun && _ticker == null) {
      _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (mounted && _scrubProgress == null) setState(() {});
      });
    } else if (!shouldRun && _ticker != null) {
      _ticker!.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _commitSeek(double fraction) {
    final totalMs = widget.duration.inMilliseconds;
    if (totalMs <= 0 || widget.onSeek == null) return;
    final target = Duration(milliseconds: (totalMs * fraction.clamp(0.0, 1.0)).round());
    widget.onSeek!(target);
  }

  @override
  Widget build(BuildContext context) {
    var position = widget.state.correctedPosition();
    if (widget.duration > Duration.zero && position > widget.duration) {
      position = widget.duration;
    }
    final liveProgress = widget.duration.inSeconds > 0
        ? (position.inMilliseconds / widget.duration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;
    final progress = _scrubProgress ?? liveProgress;
    final displayPosition = _scrubProgress != null
        ? Duration(
            milliseconds:
                (widget.duration.inMilliseconds * _scrubProgress!).round(),
          )
        : position;
    final canSeek = widget.onSeek != null && widget.duration.inSeconds > 0;
    return _ProgressAndTimes(
      progress: progress,
      position: displayPosition,
      duration: widget.duration,
      controls: widget.controls,
      onScrubUpdate: canSeek
          ? (f) => setState(() => _scrubProgress = f.clamp(0.0, 1.0))
          : null,
      onScrubEnd: canSeek
          ? (f) {
              setState(() => _scrubProgress = null);
              _commitSeek(f);
            }
          : null,
    );
  }
}

class _ProgressAndTimes extends StatelessWidget {
  final double progress;
  final Duration position;
  final Duration duration;
  final Widget? controls;
  final ValueChanged<double>? onScrubUpdate;
  final ValueChanged<double>? onScrubEnd;

  const _ProgressAndTimes({
    required this.progress,
    required this.position,
    required this.duration,
    this.controls,
    this.onScrubUpdate,
    this.onScrubEnd,
  });

  @override
  Widget build(BuildContext context) {
    final bar = _ProgressBar(
      progress: progress,
      onScrubUpdate: onScrubUpdate,
      onScrubEnd: onScrubEnd,
    );
    final controls = this.controls;
    if (controls != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          bar,
          const SizedBox(height: YahkSpacing.x1),
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${_formatDur(position)} / ${_formatDur(duration)}',
                    style: _timeStyle(context),
                  ),
                ),
              ),
              controls,
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        bar,
        const SizedBox(height: YahkSpacing.x1),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_formatDur(position), style: _timeStyle(context)),
            Text(_formatDur(duration), style: _timeStyle(context)),
          ],
        ),
      ],
    );
  }
}

TextStyle _timeStyle(BuildContext context) => MediaTextStyles.tabular(
      YahkFont.caption,
      weight: FontWeight.w400,
      color: context.yahkColors.textMuted,
      letterSpacing: 0.5,
    );

class _ProgressBar extends StatefulWidget {
  final double progress;
  final ValueChanged<double>? onScrubUpdate;
  final ValueChanged<double>? onScrubEnd;

  const _ProgressBar({
    required this.progress,
    this.onScrubUpdate,
    this.onScrubEnd,
  });

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  double _lastFraction = 0.0;

  double _fraction(double dx, double width) =>
      width > 0 ? (dx / width).clamp(0.0, 1.0) : 0.0;

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final p = widget.progress.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final bar = SizedBox(
          height: 14,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.centerLeft,
            children: [
              Positioned(
                left: 0,
                right: 0,
                child: Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: c.inkAt(0.15),
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                child: Container(
                  height: 3,
                  width: width * p,
                  decoration: BoxDecoration(
                    color: c.ink,
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
              ),
              Positioned(
                left: width * p - 5.5,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color: c.ink,
                    shape: BoxShape.circle,
                    boxShadow: MediaShadows.progressThumb, // theme-exempt: media player
                  ),
                ),
              ),
            ],
          ),
        );
        if (widget.onScrubEnd == null) return bar;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            final f = _fraction(d.localPosition.dx, width);
            _lastFraction = f;
            widget.onScrubEnd?.call(f);
          },
          onHorizontalDragStart: (d) {
            final f = _fraction(d.localPosition.dx, width);
            _lastFraction = f;
            widget.onScrubUpdate?.call(f);
          },
          onHorizontalDragUpdate: (d) {
            final f = _fraction(d.localPosition.dx, width);
            _lastFraction = f;
            widget.onScrubUpdate?.call(f);
          },
          onHorizontalDragEnd: (_) => widget.onScrubEnd?.call(_lastFraction),
          child: bar,
        );
      },
    );
  }
}

class _Controls extends StatelessWidget {
  final MusicPlayerState state;
  final bool drawerOpen;
  final VoidCallback? onPlayPause;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onShuffle;
  final VoidCallback? onRepeatCycle;
  final ValueChanged<double>? onVolumeChanged;
  final VoidCallback? onMuteToggle;
  final VoidCallback? onToggleFavorite;
  final VoidCallback? onToggleDrawer;

  /// Compact width drops secondary buttons so primary transport controls
  /// keep their full tap targets.
  final bool compact;

  const _Controls({
    required this.state,
    this.compact = false,
    this.drawerOpen = false,
    this.onPlayPause,
    this.onNext,
    this.onPrev,
    this.onShuffle,
    this.onRepeatCycle,
    this.onVolumeChanged,
    this.onMuteToggle,
    this.onToggleFavorite,
    this.onToggleDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final repeatActive = state.repeatMode != 'off';
    final isFavorite = state.currentTrack?.favorite == true;
    final canFavorite =
        onToggleFavorite != null && state.currentTrack?.uri != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!compact)
          _CIconBtn(
            icon: isFavorite ? Icons.favorite : Icons.favorite_border,
            size: 40,
            dim: !isFavorite,
            onTap: canFavorite ? onToggleFavorite : null,
          ),
        _CIconBtn(
          icon: Icons.shuffle,
          size: 44,
          dim: !state.shuffle,
          onTap: onShuffle,
        ),
        _CIconBtn(icon: Icons.skip_previous, size: YahkIcon.xl, onTap: onPrev),
        _PlayPauseButton(playing: state.isPlaying, onTap: onPlayPause),
        _CIconBtn(icon: Icons.skip_next, size: YahkIcon.xl, onTap: onNext),
        _CIconBtn(
          icon: switch (state.repeatMode) {
            'one' => Icons.repeat_one,
            _ => Icons.repeat,
          },
          size: 44,
          dim: !repeatActive,
          onTap: onRepeatCycle,
        ),
        if (!compact && onToggleDrawer != null)
          _CIconBtn(
            icon: Icons.queue_music,
            size: 40,
            dim: !drawerOpen,
            onTap: onToggleDrawer,
          ),
        const SizedBox(width: YahkSpacing.x3),
        Container(
          width: 1,
          height: 32,
          color: c.inkAt(0.15),
        ),
        const SizedBox(width: YahkSpacing.x3),
        _VolumeIcon(
          volume: state.volume,
          muted: state.muted,
          onTap: onMuteToggle,
        ),
        const SizedBox(width: YahkSpacing.x3),
        SizedBox(
          width: 100,
          child: _VolumeBar(
            value: state.muted ? 0.0 : state.volume,
            onChanged: onVolumeChanged,
          ),
        ),
      ],
    );
  }
}

/// Tap-target-enforced icon button. 64×64 box around 44–52-px icons —
/// ~6 px breathing on each side. Comfortably above the 44×44 design
/// minimum; the boxes themselves are now the visual hit zones.
class _CIconBtn extends StatelessWidget {
  final IconData icon;
  final double size;
  final bool dim;
  final VoidCallback? onTap;

  const _CIconBtn({
    required this.icon,
    required this.size,
    this.dim = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final color = dim ? c.textMuted : c.text;
    return InkResponse(
      onTap: onTap,
      radius: 32,
      containedInkWell: true,
      child: SizedBox(
        width: YahkSpacing.x16,
        height: YahkSpacing.x16,
        child: Icon(icon, size: size, color: color),
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  final bool playing;
  final VoidCallback? onTap;

  const _PlayPauseButton({required this.playing, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x1),
      child: Material(
        color: c.ink,
        shape: const CircleBorder(),
        elevation: 0,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Ink(
            width: YahkSpacing.x20,
            height: YahkSpacing.x20,
            decoration: BoxDecoration(
              color: c.ink,
              shape: BoxShape.circle,
              boxShadow: MediaShadows.playButton, // theme-exempt: media player
            ),
            child: Icon(
              playing ? Icons.pause : Icons.play_arrow,
              size: 44,
              color: c.canvas,
            ),
          ),
        ),
      ),
    );
  }
}

class _VolumeIcon extends StatelessWidget {
  final double volume;
  final bool muted;
  final VoidCallback? onTap;

  const _VolumeIcon({
    required this.volume,
    required this.muted,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final IconData icon;
    if (muted || volume <= 0) {
      icon = Icons.volume_off;
    } else if (volume < 0.33) {
      icon = Icons.volume_mute;
    } else if (volume < 0.66) {
      icon = Icons.volume_down;
    } else {
      icon = Icons.volume_up;
    }
    return InkResponse(
      onTap: onTap,
      radius: 28,
      containedInkWell: true,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Icon(icon, size: 38, color: context.yahkColors.text),
      ),
    );
  }
}

/// 100×3 volume bar with generous 36px touch height, optimistic local drag
/// state, and 80ms debounce so dragging doesn't flood MA with WS messages.
class _VolumeBar extends StatefulWidget {
  final double value;
  final ValueChanged<double>? onChanged;

  const _VolumeBar({required this.value, this.onChanged});

  @override
  State<_VolumeBar> createState() => _VolumeBarState();
}

class _VolumeBarState extends State<_VolumeBar> {
  double? _dragValue;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _emit(double dx, double maxWidth, {required bool immediate}) {
    if (widget.onChanged == null || maxWidth <= 0) return;
    final v = (dx / maxWidth).clamp(0.0, 1.0);
    setState(() => _dragValue = v);
    _debounce?.cancel();
    if (immediate) {
      widget.onChanged!(v);
      _dragValue = null;
    } else {
      _debounce = Timer(const Duration(milliseconds: 80), () {
        widget.onChanged?.call(v);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    final shown = (_dragValue ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _emit(d.localPosition.dx, width, immediate: true),
          onHorizontalDragUpdate: (d) =>
              _emit(d.localPosition.dx, width, immediate: false),
          onHorizontalDragEnd: (_) {
            final v = _dragValue;
            _debounce?.cancel();
            if (v != null) widget.onChanged?.call(v);
            setState(() => _dragValue = null);
          },
          onHorizontalDragCancel: () {
            _debounce?.cancel();
            setState(() => _dragValue = null);
          },
          child: SizedBox(
            height: 36,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: c.inkAt(0.15),
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
                Container(
                  height: 3,
                  width: width * shown,
                  decoration: BoxDecoration(
                    color: c.ink,
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String _formatDur(Duration d) {
  if (d.inSeconds <= 0) return '0:00';
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

