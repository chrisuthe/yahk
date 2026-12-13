import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/media_tokens.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../config/hub_config.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';
import '../../../widgets/glass_panel.dart';
import 'player_row.dart';

/// Multi-room control popover.
///
/// Tap outside the inner card or the close button to dismiss.
///
/// The popover surfaces three concerns:
///   - Destination selection and inline group inspection
///   - The active group's identity (name, member count, current track,
///     "Transfer here" to move the playing queue here)
///   - Membership / per-player volume / mute on the active group
class PlayersPopover extends StatelessWidget {
  final VoidCallback onClose;

  const PlayersPopover({super.key, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Dim + frost the underlying screen. Tap-outside dismiss is on
        // this layer; the inner card swallows taps.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onClose,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: MediaGlass.popoverDimSigma,
              sigmaY: MediaGlass.popoverDimSigma,
            ),
            child: const ColoredBox(color: MediaColors.popoverDim),
          ),
        ),
        Positioned(
          top: 12,
          bottom: 12,
          right: 12,
          width: MediaQuery.sizeOf(context).width < 500
              ? MediaQuery.sizeOf(context).width - 24
              : 460,
          child: GestureDetector(
            onTap: () {}, // swallow taps so they don't dismiss
            child: DecoratedBox(
              decoration: BoxDecoration(
                boxShadow: MediaShadows.popover,
                borderRadius: BorderRadius.circular(MediaRadii.popover),
              ),
              child: GlassPanel(
                borderRadius: BorderRadius.circular(MediaRadii.popover),
                child: _PopoverContent(onClose: onClose),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Group {
  final String leaderId;
  final String name;
  final int memberCount;
  final bool playing;

  const _Group({
    required this.leaderId,
    required this.name,
    required this.memberCount,
    required this.playing,
  });
}

class _PopoverContent extends ConsumerWidget {
  final VoidCallback onClose;
  const _PopoverContent({required this.onClose});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targets = ref.watch(musicDestinationsProvider);
    final id = ref.watch(musicTargetProvider(false));
    final music = ref.watch(musicAssistantServiceProvider);
    final saved = ref.watch(hubConfigProvider).defaultMusicZone;
    final temporary = ref.watch(selectedPlayerProvider) != null;
    void select(String? value) =>
        ref.read(selectedPlayerProvider.notifier).state = value;
    if (id == null) {
      return Column(
        children: [
          _Header(onClose: onClose),
          const Text('No players available'),
          if (temporary)
            TextButton(
              onPressed: () => select(null),
              child: const Text('Use default'),
            ),
        ],
      );
    }
    final rooms = targets.rooms;
    final leader = rooms[id]!;
    final members = targets.members[id]!;
    final groups =
        [
          for (final entry in targets.destinations)
            _Group(
              leaderId: entry.key,
              name: targets.labels[entry.key]!,
              memberCount: targets.members[entry.key]!.length,
              playing: entry.value.isPlaying,
            ),
        ]..sort((a, b) {
          if (a.leaderId == b.leaderId) return 0;
          if (a.leaderId == id) return -1;
          if (b.leaderId == id) return 1;
          if (a.playing != b.playing) return a.playing ? -1 : 1;
          if ((a.memberCount > 1) != (b.memberCount > 1)) {
            return a.memberCount > 1 ? -1 : 1;
          }
          return a.name.compareTo(b.name);
        });
    final queue = music.queueIdFor(id);
    final defaultName = saved == null || saved.isEmpty
        ? 'Automatic'
        : targets.labels[saved] ?? '$saved (unavailable)';
    final source = leader.isPlaying
        ? null
        : groups
              .where(
                (g) =>
                    g.leaderId != id &&
                    rooms[g.leaderId]!.hasTrack &&
                    music.queueIdFor(g.leaderId) != queue,
              )
              .firstOrNull;
    final track = source == null
        ? leader.currentTrack
        : rooms[source.leaderId]!.currentTrack;
    final status = switch (leader.playbackState) {
      PlaybackState.playing => 'Playing',
      PlaybackState.paused => 'Paused',
      PlaybackState.stopped => 'Stopped',
      PlaybackState.idle => 'Idle',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(onClose: onClose),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                targets.labels[id]!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: YahkFont.title,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '$status · ${members.length} ${members.length == 1 ? 'room' : 'rooms'}',
              ),
              if (saved != id)
                Text(
                  '${temporary ? 'Temporary · ' : ''}Default: $defaultName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: YahkFont.caption),
                ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (saved == id)
                    const Text('Saved default')
                  else
                    TextButton(
                      onPressed: () => ref
                          .read(hubConfigProvider.notifier)
                          .update((c) => c.copyWith(defaultMusicZone: id)),
                      child: const Text('Make default'),
                    ),
                  if (temporary)
                    TextButton(
                      onPressed: () => select(null),
                      child: const Text('Use default'),
                    ),
                ],
              ),
              const SizedBox(height: YahkSpacing.x2),
            ],
          ),
        ),
        if (track != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _NowPlayingSummary(
              track: track,
              source: source?.name,
              onTransferHere: source != null
                  ? () => music.transferQueue(
                      music.queueIdFor(source.leaderId),
                      queue,
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 14),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: _GroupVolume(
            key: ValueKey(id),
            level: leader.volume,
            onChanged: (v) => music.setGroupVolume(id, v),
          ),
        ),
        const Divider(
          height: 1,
          thickness: 1,
          color: Color.fromRGBO(255, 255, 255, 0.06),
        ),
        Expanded(
          child: _PlayerList(
            key: ValueKey(id),
            groups: groups,
            activeId: id,
            targets: targets,
            music: music,
            onSelect: select,
          ),
        ),
        const Divider(
          height: 1,
          thickness: 1,
          color: Color.fromRGBO(255, 255, 255, 0.06),
        ),
        _Footer(
          onPauseAll: music.pauseAll,
          onStopGroup: () => music.stopPlayer(id),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  final VoidCallback onClose;
  const _Header({required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, YahkSpacing.x3),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'PLAYERS',
              style: TextStyle(
                fontSize: YahkFont.caption,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
                color: Color.fromRGBO(255, 255, 255, 0.55),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Close players',
            icon: const Icon(Icons.close, color: Colors.white, size: 18),
            onPressed: onClose,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

class _PlayerList extends StatefulWidget {
  final List<_Group> groups;
  final String activeId;
  final MusicDestinations targets;
  final MusicAssistantService music;
  final ValueChanged<String> onSelect;

  const _PlayerList({
    super.key,
    required this.groups,
    required this.activeId,
    required this.targets,
    required this.music,
    required this.onSelect,
  });

  @override
  State<_PlayerList> createState() => _PlayerListState();
}

class _PlayerListState extends State<_PlayerList> {
  late String? _expanded = widget.activeId;

  Widget _room(String id, {required bool nested}) {
    final target = widget.activeId;
    final inGroup = widget.targets.leaderOf(id) == target;
    return PlayerRow(
      key: ValueKey(id),
      player: widget.targets.rooms[id]!,
      name: widget.targets.labels[id]!,
      inGroup: inGroup,
      isLeader: nested && widget.targets.leaderOf(id) == id,
      onSelect: nested ? null : () => widget.onSelect(id),
      onMembershipToggle: id == target
          ? null
          : () => inGroup
                ? widget.music.setMembers(target, remove: [id])
                : widget.music.setMembers(target, add: [id]),
      onVolumeChanged: (v) => widget.music.setVolume(id, v),
      onMuteToggle: (m) => widget.music.setMute(id, m),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.yahkColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        children: [
          for (final group in widget.groups) ...[
            Material(
              key: ValueKey(group.leaderId),
              color: colors.inkAt(
                group.leaderId == widget.activeId ? 0.12 : 0.035,
              ),
              borderRadius: BorderRadius.circular(MediaRadii.hero),
              child: group.memberCount == 1
                  ? _room(group.leaderId, nested: false)
                  : _group(group),
            ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Widget _group(_Group group) {
    final id = group.leaderId;
    final open = _expanded == id;
    final active = widget.activeId == id;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                selected: active,
                button: true,
                child: InkWell(
                  onTap: () => widget.onSelect(id),
                  child: SizedBox(
                    height: 56,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          child: Icon(
                            active ? Icons.check_circle : Icons.speaker_group,
                            size: 20,
                            color: active
                                ? MediaColors.sendspinGreen
                                : context.yahkColors.textSecondary,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            group.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: YahkFont.label,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (group.playing)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Icon(
                              Icons.graphic_eq,
                              semanticLabel: 'Playing',
                              size: 18,
                              color: MediaColors.sendspinGreen,
                            ),
                          ),
                        Text(
                          '${group.memberCount} rooms',
                          style: TextStyle(
                            color: context.yahkColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              expanded: open,
              child: IconButton(
                tooltip: '${open ? 'Hide' : 'Show'} members of ${group.name}',
                icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                onPressed: () => setState(() => _expanded = open ? null : id),
              ),
            ),
          ],
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: 20),
            child: Column(
              children: [
                for (final member in widget.targets.members[id]!)
                  _room(member, nested: true),
              ],
            ),
          ),
      ],
    );
  }
}

class _NowPlayingSummary extends StatelessWidget {
  final MusicTrack track;
  final String? source;
  final VoidCallback? onTransferHere;

  const _NowPlayingSummary({
    required this.track,
    required this.source,
    required this.onTransferHere,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.04),
        borderRadius: BorderRadius.circular(MediaRadii.hero),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.graphic_eq,
            size: YahkIcon.xs,
            color: MediaColors.sendspinGreen,
          ),
          const SizedBox(width: YahkSpacing.x2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  source == null ? track.title : 'From $source: ${track.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: YahkFont.caption,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: YahkFont.caption,
                    fontWeight: FontWeight.w400,
                    color: Color.fromRGBO(255, 255, 255, 0.55),
                  ),
                ),
              ],
            ),
          ),
          if (onTransferHere != null) ...[
            const SizedBox(width: 10),
            Material(
              color: const Color.fromRGBO(255, 255, 255, 0.08),
              borderRadius: BorderRadius.circular(MediaRadii.pill),
              child: InkWell(
                onTap: onTransferHere,
                borderRadius: BorderRadius.circular(MediaRadii.pill),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Text(
                    'Transfer here',
                    style: TextStyle(
                      fontSize: YahkFont.caption,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _GroupVolume extends StatelessWidget {
  final double level;
  final ValueChanged<double> onChanged;

  const _GroupVolume({super.key, required this.level, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.speaker_group, size: YahkIcon.xs, color: Colors.white),
        const SizedBox(width: YahkSpacing.x3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Group volume',
                      style: TextStyle(
                        fontSize: YahkFont.caption,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Text(
                    '${(level * 100).round()}',
                    style: MediaTextStyles.tabular(
                      YahkFont.caption,
                      weight: FontWeight.w500,
                      color: const Color.fromRGBO(
                        255,
                        255,
                        255,
                        MediaTextOpacity.tertiary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _GroupSlider(value: level, onChanged: onChanged),
            ],
          ),
        ),
      ],
    );
  }
}

class _GroupSlider extends StatefulWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const _GroupSlider({required this.value, required this.onChanged});

  @override
  State<_GroupSlider> createState() => _GroupSliderState();
}

class _GroupSliderState extends State<_GroupSlider> {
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
                    color: const Color.fromRGBO(255, 255, 255, 0.12),
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
                Container(
                  height: 3,
                  width: width * shown,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(MediaRadii.progress),
                  ),
                ),
                Positioned(
                  left: width * shown - 6,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                      color: Colors.white,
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

class _Footer extends StatelessWidget {
  final VoidCallback onPauseAll;
  final VoidCallback onStopGroup;

  const _Footer({required this.onPauseAll, required this.onStopGroup});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(
        children: [
          _FooterButton(
            icon: Icons.pause,
            label: 'Pause all',
            onTap: onPauseAll,
          ),
          const Spacer(),
          _FooterButton(label: 'Stop group', onTap: onStopGroup, danger: true),
        ],
      ),
    );
  }
}

class _FooterButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  const _FooterButton({
    this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final fg = danger ? MediaColors.danger : Colors.white;
    return Material(
      color: const Color.fromRGBO(255, 255, 255, 0.08),
      borderRadius: BorderRadius.circular(MediaRadii.hero),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MediaRadii.hero),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 11, color: fg),
                const SizedBox(width: 6),
              ],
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
