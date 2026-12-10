import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import '../../services/plex/livetv/plex_livetv_service.dart';
import '../../services/plex/livetv/plex_livetv_state.dart';
import '../../services/plex/livetv/plex_livetv_wire.dart';
import '../../widgets/themed_background.dart';
import '../../widgets/yahk_empty_mascot.dart';

/// Live TV channel grid. Tapping a channel tunes it; the actual playback is
/// rendered by [LiveTvOverlay] (mounted in HubShell), driven off the same
/// service state.
class LiveTvScreen extends ConsumerStatefulWidget {
  final bool isActive;
  const LiveTvScreen({super.key, this.isActive = false});

  @override
  ConsumerState<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends ConsumerState<LiveTvScreen> {
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    // Resolve the server + channels once, after first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_resolved) {
        _resolved = true;
        ref.read(plexLiveTvServiceProvider).resolve();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(plexLiveTvStateProvider).valueOrNull ??
        const PlexLiveTvState();

    if (state.needsSetup) {
      return const _Centered(
        mascot: YahkEmptyMascotKind.liveTv,
        text: 'Pair Plex in Settings to watch Live TV.',
      );
    }

    return ThemedBackground.screen(
      child: Padding(
        padding: const EdgeInsets.all(YahkSpacing.x4),
        child: GridView.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            childAspectRatio: 1.6,
            crossAxisSpacing: YahkSpacing.x3,
            mainAxisSpacing: YahkSpacing.x3,
          ),
          itemCount: state.channels.length,
          itemBuilder: (context, i) {
            final ch = state.channels[i];
            return _ChannelTile(
              channel: ch,
              onTap: () => ref.read(plexLiveTvServiceProvider).tune(ch),
            );
          },
        ),
      ),
    );
  }
}

class _ChannelTile extends StatelessWidget {
  final PlexChannel channel;
  final VoidCallback onTap;
  const _ChannelTile({required this.channel, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Material(
      color: c.card,
      borderRadius: const BorderRadius.all(Radius.circular(10)),
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(10)),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(YahkSpacing.x3),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                channel.number,
                style: TextStyle(
                  color: c.accentText,
                  fontSize: YahkFont.title,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: YahkSpacing.x1),
              Text(
                channel.callSign,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: c.textSecondary,
                  fontSize: YahkFont.label,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Centered extends StatelessWidget {
  final YahkEmptyMascotKind mascot;
  final String text;
  const _Centered({required this.mascot, required this.text});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return ThemedBackground.screen(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            YahkEmptyMascot(mascot),
            const SizedBox(height: YahkSpacing.x3),
            Text(
              text,
              style: TextStyle(color: c.textMuted, fontSize: YahkFont.body),
            ),
          ],
        ),
      ),
    );
  }
}
