import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';

/// Right-pane content for the bottom shelf when expanded: live multi-room
/// Mixer. Library browsing has its own dedicated overlay reachable via the
/// Search & Browse chip in the top chrome.
class BrowseShelves extends StatelessWidget {
  final String playerId;

  const BrowseShelves({super.key, required this.playerId});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'MIXER',
          style: TextStyle(
            fontSize: YahkFont.caption,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: context.yahkColors.textMuted,
          ),
        ),
        const SizedBox(height: YahkSpacing.x3),
        Expanded(
          child: _MixerPane(activePlayerId: playerId),
        ),
      ],
    );
  }
}

/// Mixer tab — per-player rows with playing-dot, name, optional
/// SENDSPIN badge, group volume readout, volume bar, and per-row
/// play/pause. Pulled live from `maAllPlayersProvider`.
class _MixerPane extends ConsumerWidget {
  final String activePlayerId;
  const _MixerPane({required this.activePlayerId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allPlayers =
        ref.watch(maAllPlayersProvider).valueOrNull ?? const {};
    final music = ref.watch(musicAssistantServiceProvider);
    final players = allPlayers.values
        .where((p) => p.activeZoneId != null && p.available)
        .toList();
    final c = context.yahkColors;
    if (players.isEmpty) {
      return Center(
        child: Text(
          'No players',
          style: TextStyle(
            fontSize: YahkFont.caption,
            color: c.textMuted,
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: players.length,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        thickness: 1,
        color: c.inkAt(0.05),
      ),
      itemBuilder: (_, i) {
        final p = players[i];
        return _MixerRow(
          player: p,
          onPlayPause: () => music.playPause(p.activeZoneId!),
          onVolume: (v) => music.setVolume(p.activeZoneId!, v),
        );
      },
    );
  }
}

class _MixerRow extends StatelessWidget {
  final MusicPlayerState player;
  final VoidCallback onPlayPause;
  final ValueChanged<double> onVolume;

  const _MixerRow({
    required this.player,
    required this.onPlayPause,
    required this.onVolume,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x2),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: player.isPlaying
                  ? MediaColors.sendspinGreen
                  : c.inkAt(0.25),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    player.activeZoneName ?? player.activeZoneId ?? '?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: YahkFont.caption,
                      fontWeight: FontWeight.w600,
                      color: c.text,
                    ),
                  ),
                ),
                if (player.isSendspinPlayer) ...[
                  const SizedBox(width: 6),
                  const _SendspinBadge(),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: YahkSpacing.x8,
            child: Text(
              '${(player.volume * 100).round()}',
              textAlign: TextAlign.right,
              style: MediaTextStyles.tabular(
                YahkFont.caption,
                color: c.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: YahkSpacing.x2),
          SizedBox(
            width: YahkSpacing.x20,
            child: _ThinVolumeBar(
              value: player.muted ? 0.0 : player.volume,
              onChanged: onVolume,
            ),
          ),
          const SizedBox(width: YahkSpacing.x2),
          InkResponse(
            onTap: onPlayPause,
            radius: 18,
            child: SizedBox(
              width: 36,
              height: 36,
              child: Icon(
                player.isPlaying ? Icons.pause : Icons.play_arrow,
                size: YahkIcon.xs,
                color: c.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SendspinBadge extends StatelessWidget {
  const _SendspinBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: MediaColors.sendspinGreen,
        borderRadius: BorderRadius.circular(2),
      ),
      child: const Text(
        'SENDSPIN',
        style: TextStyle(
          fontSize: 8,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: Colors.black, // theme-exempt: media player
        ),
      ),
    );
  }
}

class _ThinVolumeBar extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const _ThinVolumeBar({required this.value, required this.onChanged});

  @override
  State<_ThinVolumeBar> createState() => _ThinVolumeBarState();
}

class _ThinVolumeBarState extends State<_ThinVolumeBar> {
  double? _dragValue;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _emit(double dx, double width, {required bool immediate}) {
    if (width <= 0) return;
    final v = (dx / width).clamp(0.0, 1.0);
    setState(() => _dragValue = v);
    _debounce?.cancel();
    if (immediate) {
      widget.onChanged(v);
      _dragValue = null;
    } else {
      _debounce = Timer(const Duration(milliseconds: 80), () {
        widget.onChanged(v);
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
            if (v != null) widget.onChanged(v);
            setState(() => _dragValue = null);
          },
          onHorizontalDragCancel: () {
            _debounce?.cancel();
            setState(() => _dragValue = null);
          },
          child: SizedBox(
            height: 32,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: c.inkAt(0.12),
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
