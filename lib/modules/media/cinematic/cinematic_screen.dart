import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/classic_theme_scope.dart';
import '../../../app/theme/yahk_colors.dart';
import '../../../app/tokens/tokens.dart';
import '../../../config/hub_config.dart';
import '../../../models/music_state.dart';
import '../../../services/music_assistant_service.dart';
import '../../../widgets/themed_background.dart';
import '../../../widgets/yahk_empty_mascot.dart';
import 'browse_overlay.dart';
import 'cinematic_backdrop.dart';
import 'cinematic_bottom_shelf.dart';
import 'cinematic_hero.dart';
import 'drawer_state.dart';
import 'idle_quick_start.dart';
import 'mini_bar.dart';
import 'players_popover.dart';
import 'top_chrome.dart';

/// Root scaffold for the cinematic music player.
///
/// The bottom shelf is a continuous-drag drawer. Drag gestures on the
/// shelf header track the finger directly via [_shelfHeight]; on
/// release we animate to the nearest detent (`DrawerDetents`). Hero
/// dimensions, opacity, and structural visibility are all derived
/// from `_shelfHeight` via [DrawerMetrics] — no implicit animations
/// involved, because implicit animations have a duration and would
/// lag the finger.
class CinematicScreen extends ConsumerStatefulWidget {
  const CinematicScreen({super.key});

  @override
  ConsumerState<CinematicScreen> createState() => _CinematicScreenState();
}

class _CinematicScreenState extends ConsumerState<CinematicScreen>
    with SingleTickerProviderStateMixin {
  // Initial drawer position: minimal (transport-only). User drags up
  // for the expanded view.
  double _shelfHeight = DrawerDetents.minimal;
  bool _playersOpen = false;
  bool _browseOpen = false;

  late final AnimationController _snapController;
  CurvedAnimation? _snapCurve;
  Animation<double>? _snapAnim;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: kDrawerTransitionDuration,
    )..addListener(_onSnapTick);
  }

  @override
  void dispose() {
    _snapController.removeListener(_onSnapTick);
    _snapCurve?.dispose();
    _snapController.dispose();
    super.dispose();
  }

  void _onSnapTick() {
    final anim = _snapAnim;
    if (!mounted || anim == null) return;
    setState(() => _shelfHeight = anim.value);
  }

  void _onDrawerDragStart(DragStartDetails _) {
    // Cancel any in-flight snap so the user is in control immediately.
    _snapController.stop();
  }

  void _onDrawerDragUpdate(DragUpdateDetails details, double expandedHeight) {
    // Drag DOWN (positive dy) shrinks the shelf; drag UP grows it.
    setState(() {
      _shelfHeight = (_shelfHeight - details.delta.dy)
          .clamp(DrawerDetents.minimal, expandedHeight);
    });
  }

  void _animateShelfTo(double target) {
    final from = _shelfHeight;
    if ((from - target).abs() < 0.5) return;
    _snapCurve?.dispose();
    _snapCurve = CurvedAnimation(
      parent: _snapController,
      curve: Curves.easeOutCubic,
    );
    _snapAnim = Tween<double>(begin: from, end: target).animate(_snapCurve!);
    _snapController.forward(from: 0);
  }

  void _onDrawerDragEnd(DragEndDetails _, double expandedHeight) {
    _animateShelfTo(
      DrawerDetents.nearest(_shelfHeight, expandedHeight: expandedHeight),
    );
  }

  void _toggleDrawer(double expandedHeight) {
    final isExpanded =
        _shelfHeight > (DrawerDetents.minimal + expandedHeight) / 2;
    _animateShelfTo(isExpanded ? DrawerDetents.minimal : expandedHeight);
  }

  void _togglePlayers() {
    setState(() => _playersOpen = !_playersOpen);
  }

  void _toggleBrowse() {
    setState(() => _browseOpen = !_browseOpen);
  }

  /// With no current track the backdrop is just its black base under a
  /// vignette that is invisible on black, so the idle state sits on the
  /// theme's screen background instead. Any track, with art or without,
  /// keeps the cinematic backdrop.
  Widget _backdrop(MusicPlayerState? player) {
    if (player?.currentTrack == null) {
      return const ThemedBackground.screen(child: SizedBox.expand());
    }
    return RepaintBoundary(
      child: CinematicBackdrop(imageUrl: player!.currentTrack!.imageUrl),
    );
  }

  @override
  Widget build(BuildContext context) {
    final music = ref.watch(musicAssistantServiceProvider);
    final isConnected =
        ref.watch(maConnectedProvider).valueOrNull ?? music.isConnected;
    final allPlayers =
        ref.watch(maAllPlayersProvider).valueOrNull ?? const {};
    final config = ref.watch(hubConfigProvider);
    final manualSelection = ref.watch(selectedPlayerProvider);

    final validPlayers = Map.fromEntries(
        allPlayers.entries.where((e) => e.key.isNotEmpty && e.value.available));
    final playerId = (manualSelection != null &&
            validPlayers.containsKey(manualSelection))
        ? manualSelection
        : pickDefaultPlayer(validPlayers, config);
    final state = playerId != null ? validPlayers[playerId] : null;

    if (!isConnected) {
      return const _NotConnected();
    }

    // The player is Classic while a track is on; with none, the chrome
    // follows the app theme. The dark-glass overlays are pinned Classic.
    Widget themed(Widget screen) => ClassicThemeScope(
        pinned: state?.currentTrack != null, child: screen);

    if (_browseOpen) {
      return themed(Stack(
        fit: StackFit.expand,
        children: [
          _backdrop(state),
          Positioned(
            top: 18,
            left: 18,
            right: 18,
            bottom: 108,
            child: ClassicThemeScope(
              child: BrowseOverlay(
                playerId: playerId,
                onClose: _toggleBrowse,
              ),
            ),
          ),
          if (state != null)
            Positioned(
              left: 18,
              right: 18,
              bottom: 18,
              child: MiniBar(
                state: state,
                onExpand: _toggleBrowse,
                onPlayPause: playerId == null
                    ? null
                    : () => music.playPause(playerId),
                onNext: playerId == null
                    ? null
                    : () => music.nextTrack(playerId),
                onPrev: playerId == null
                    ? null
                    : () => music.previousTrack(playerId),
                onPlayersTap: _togglePlayers,
              ),
            ),
          if (_playersOpen)
            ClassicThemeScope(child: PlayersPopover(onClose: _togglePlayers)),
        ],
      ));
    }

    final viewportHeight = MediaQuery.sizeOf(context).height;
    final expandedHeight = DrawerDetents.expandedFor(viewportHeight);
    final effectiveShelfHeight =
        _shelfHeight.clamp(DrawerDetents.minimal, expandedHeight);
    final metrics = DrawerMetrics.fromShelfHeight(
      effectiveShelfHeight,
      viewportHeight: viewportHeight,
    );

    return themed(Stack(
      fit: StackFit.expand,
      children: [
        _backdrop(state),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: TopChrome(
            activePlayer: state,
            onSearchTap: _toggleBrowse,
            onPlayersTap: _togglePlayers,
          ),
        ),
        Positioned(
          top: metrics.heroTop,
          bottom: (playerId != null && state != null) ? metrics.heroBottom : 24,
          left: 0,
          right: 0,
          child: state?.currentTrack != null
              ? CinematicHero(
                  track: state!.currentTrack,
                  metrics: metrics,
                  isSendspinPlayer: state.isSendspinPlayer,
                )
              : IdleQuickStart(
                  playerId: playerId,
                  playerName: state?.activeZoneName,
                  onOpenBrowse: _toggleBrowse,
                ),
        ),
        if (playerId != null && state != null)
          Positioned(
            left: 18,
            right: 18,
            bottom: metrics.shelfBottomInset,
            child: CinematicBottomShelf(
              state: state,
              playerId: playerId,
              metrics: metrics,
              onDragStart: _onDrawerDragStart,
              onDragUpdate: (d) => _onDrawerDragUpdate(d, expandedHeight),
              onDragEnd: (d) => _onDrawerDragEnd(d, expandedHeight),
              onPlayPause: () => music.playPause(playerId),
              onNext: () => music.nextTrack(playerId),
              onPrev: () => music.previousTrack(playerId),
              onShuffle: () => music.setShuffle(playerId, !state.shuffle),
              onRepeatCycle: () => music.setRepeat(
                playerId,
                switch (state.repeatMode) {
                  'off' => 'all',
                  'all' => 'one',
                  _ => 'off',
                },
              ),
              onVolumeChanged: (v) => music.setVolume(playerId, v),
              onMuteToggle: () => music.setMute(playerId, !state.muted),
              onSeek: (pos) => music.seek(playerId, pos.inSeconds),
              onToggleFavorite: () {
                final track = state.currentTrack;
                if (track == null || track.uri == null) return;
                if (track.favorite == true &&
                    track.mediaType != null &&
                    track.itemId != null) {
                  music.removeFavorite(track.mediaType!, track.itemId!);
                } else {
                  music.addFavorite(track.uri!);
                }
              },
              onToggleDrawer: () => _toggleDrawer(expandedHeight),
            ),
          ),
        if (_playersOpen)
          ClassicThemeScope(child: PlayersPopover(onClose: _togglePlayers)),
      ],
    ));
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected();

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return ThemedBackground.screen(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(YahkSpacing.x10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const YahkEmptyMascot(YahkEmptyMascotKind.music),
              const SizedBox(height: YahkSpacing.x3),
              Text(
                'Music Assistant not connected',
                style: TextStyle(
                  fontSize: YahkFont.bodyLg,
                  fontWeight: FontWeight.w500,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: YahkSpacing.x2),
              Text(
                'Configure the MA URL in Settings to connect.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: YahkFont.label,
                  color: c.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
