import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../models/music_state.dart';

/// One row in the PlayersPopover members list.
class PlayerRow extends StatelessWidget {
  final MusicPlayerState player;
  final String name;
  final bool inGroup;
  final bool isLeader;
  final VoidCallback? onSelect;
  final VoidCallback? onMembershipToggle;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<bool> onMuteToggle;

  const PlayerRow({
    super.key,
    required this.player,
    required this.name,
    required this.inGroup,
    required this.isLeader,
    required this.onSelect,
    required this.onMembershipToggle,
    required this.onVolumeChanged,
    required this.onMuteToggle,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.yahkColors;
    final selected = onSelect != null && inGroup;
    final volume = (player.volume * 100).round();
    final higher = (volume + 5).clamp(0, 100);
    final lower = (volume - 5).clamp(0, 100);
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: Semantics(
            button: onSelect != null,
            selected: onSelect == null ? null : selected,
            child: InkWell(
              onTap: onSelect,
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    if (onSelect != null)
                      SizedBox(
                        width: 44,
                        child: Icon(
                          selected ? Icons.check_circle : Icons.speaker,
                          size: 20,
                          color: selected
                              ? MediaColors.sendspinGreen
                              : colors.textSecondary,
                        ),
                      )
                    else
                      const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: YahkFont.label,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (isLeader ||
                              player.isPlaying ||
                              player.isSendspinPlayer)
                            Text(
                              isLeader
                                  ? 'Leader'
                                  : player.isPlaying
                                  ? 'Playing'
                                  : 'Sendspin',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: MediaColors.sendspinGreen,
                                fontSize: YahkFont.caption,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: player.muted ? 'Unmute $name' : 'Mute $name',
          onPressed: () => onMuteToggle(!player.muted),
          icon: Icon(
            player.muted ? Icons.volume_off : Icons.volume_up,
            size: 18,
            color: player.muted
                ? MediaColors.muteActiveText
                : colors.textSecondary,
          ),
        ),
        Expanded(
          child: Semantics(
            label: '$name volume',
            slider: true,
            value: '$volume%',
            increasedValue: '$higher%',
            decreasedValue: '$lower%',
            onIncrease: () => onVolumeChanged(higher / 100),
            onDecrease: () => onVolumeChanged(lower / 100),
            child: _ThinSlider(
              value: player.muted ? 0.0 : player.volume,
              dim: player.muted,
              onChanged: onVolumeChanged,
            ),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '$volume',
            textAlign: TextAlign.right,
            style: MediaTextStyles.tabular(
              YahkFont.caption,
              color: colors.textSecondary,
            ),
          ),
        ),
        if (onMembershipToggle != null)
          IconButton(
            tooltip: inGroup ? 'Remove $name from group' : 'Add $name to group',
            onPressed: onMembershipToggle,
            icon: Icon(
              inGroup ? Icons.remove_circle_outline : Icons.add_circle_outline,
            ),
          )
        else
          const SizedBox(width: 48),
      ],
    );
  }
}

class _ThinSlider extends StatefulWidget {
  final double value;
  final bool dim;
  final ValueChanged<double> onChanged;

  const _ThinSlider({
    required this.value,
    required this.dim,
    required this.onChanged,
  });

  @override
  State<_ThinSlider> createState() => _ThinSliderState();
}

class _ThinSliderState extends State<_ThinSlider> {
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
    final shown = (_dragValue ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _emit(d.localPosition.dx, width, immediate: true),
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
                    color: const Color.fromRGBO(255, 255, 255, 0.12),
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
                Container(
                  height: 3,
                  width: width * shown,
                  decoration: BoxDecoration(
                    color: widget.dim
                        ? const Color.fromRGBO(255, 255, 255, 0.30)
                        : Colors.white,
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
                Positioned(
                  left: width * shown - 6,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: widget.dim
                          ? const Color.fromRGBO(255, 255, 255, 0.50)
                          : Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: MediaShadows.sliderThumb,
                    ),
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
