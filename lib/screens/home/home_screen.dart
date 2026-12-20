import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/idle_controller.dart';
import '../../app/theme/classic_theme_scope.dart';
import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../config/person.dart';
import '../../modules/calendar/calendar_glance.dart';
import '../../modules/lists/chore_glance.dart';
import '../../services/activity_service.dart';
import '../../services/toast_service.dart';
import '../../services/music_assistant_service.dart';
import '../../services/people.dart';
import '../../services/photo_providers.dart';
import '../../services/weather_service.dart';
import '../../utils/weather_icon_mapping.dart';
import '../../utils/weather_utils.dart';
import '../timer/timer_screen.dart';
import '../weather/weather_screen.dart';
import '../../services/timer_service.dart';
import '../../utils/time_format.dart';
import '../../widgets/person_avatar.dart';

part 'activity_status.dart';

/// Standard text shadows for legibility over full-bleed photos.
const _textShadows = [
  Shadow(offset: Offset(0, 2), blurRadius: 8, color: Color(0xB4000000)),
  Shadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x82000000)),
];

const _iconShadows = _textShadows;

/// Size of the clock and the temperature in the bottom panel.
const double _panelNumeralSize = 76;

/// The home screen — transparent overlay on the photo carousel.
class HomeScreen extends ConsumerWidget {
  final String? dateLabel;
  final VoidCallback? onSkipPhoto;
  final VoidCallback? onSkipPhotoBack;
  final VoidCallback? onChevronTap;
  final VoidCallback? onNowPlayingTap;
  final VoidCallback? onCalendarTap;
  final VoidCallback? onListsTap;
  final Widget activities;

  const HomeScreen({
    super.key,
    this.dateLabel,
    this.onSkipPhoto,
    this.onSkipPhotoBack,
    this.onChevronTap,
    this.onNowPlayingTap,
    this.onCalendarTap,
    this.onListsTap,
    this.activities = const ActivityStatus(),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final timerService = ref.watch(timerServiceProvider);
    final weatherAsync = ref.watch(weatherStateProvider);
    final weather = weatherAsync.valueOrNull;

    return ClassicThemeScope(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomMultiChildLayout(
            delegate: _HomeLayout(MediaQuery.paddingOf(context)),
            children: [
              LayoutId(
                id: _Slot.player,
                child: _NowPlayingPill(onTap: onNowPlayingTap),
              ),
              LayoutId(id: _Slot.activities, child: activities),
              LayoutId(
                id: _Slot.glances,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _TimerPill(
                      timerService: timerService,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          settings: const RouteSettings(name: 'timer'),
                          builder: (_) => const TimerScreen(),
                        ),
                      ),
                    ),
                    const SizedBox(height: YahkSpacing.x4),
                    ChoreGlance(onTap: onListsTap),
                    CalendarGlance(onTap: onCalendarTap),
                    _ClockWeatherPanel(dateLabel: dateLabel, weather: weather),
                  ],
                ),
              ),
            ],
          ),
  
          // Photo chevrons — pass through taps when hidden
          _ChevronOverlay(
            onSkipForward: () {
              onChevronTap?.call();
              onSkipPhoto?.call();
            },
            onSkipBack: () {
              onChevronTap?.call();
              onSkipPhotoBack?.call();
            },
          ),
        ],
      ),
    );
  }
}

enum _Slot { player, glances, activities }

/// Measure both existing bands first: activities may use spare room, never
/// change the size or position of the player, glances or photo controls.
class _HomeLayout extends MultiChildLayoutDelegate {
  _HomeLayout(this.insets);

  final EdgeInsets insets;

  @override
  void performLayout(Size size) {
    final player = layoutChild(_Slot.player, const BoxConstraints());
    positionChild(_Slot.player,
        Offset(size.width - player.width - YahkSpacing.x4, YahkSpacing.x4));
    final glances = layoutChild(_Slot.glances, BoxConstraints.tightFor(
        width: math.max(0, size.width - 2 * YahkSpacing.x6)));
    final bottomTop = size.height - glances.height - YahkSpacing.x5;
    positionChild(_Slot.glances, Offset(YahkSpacing.x6, bottomTop));

    final left = math.max(YahkSpacing.x6, insets.left);
    final right = math.max(YahkSpacing.x6, insets.right);
    final top = math.max(math.max(136.0, insets.top),
        YahkSpacing.x4 + player.height + YahkSpacing.x3);
    const chevronRadius = YahkIcon.lg / 2 + YahkSpacing.x3;
    final bottom = math.min(size.height / 2 - chevronRadius,
        math.min(bottomTop, size.height - insets.bottom));
    layoutChild(_Slot.activities, BoxConstraints(
      maxWidth: math.max(0, size.width - left - right),
      maxHeight: math.max(0, bottom - top - YahkSpacing.x3),
    ));
    positionChild(_Slot.activities, Offset(left, top));
  }

  @override
  bool shouldRelayout(_HomeLayout oldDelegate) => insets != oldDelegate.insets;
}

/// Clock + date + memory label | Weather, on one line over a light scrim.
///
/// Each side scales down rather than overflowing, so a 24h clock, a long
/// condition label or a narrow portrait canvas still fits.
class _ClockWeatherPanel extends ConsumerWidget {
  final String? dateLabel;
  final dynamic weather;
  const _ClockWeatherPanel({this.dateLabel, this.weather});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people = ref.watch(hubConfigProvider.select((c) => c.people));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
          horizontal: YahkSpacing.x5, vertical: YahkSpacing.x4),
      decoration: BoxDecoration(
        // Lighter than the calendar glance card it sits under.
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(CalendarRadii.glance),
      ),
      child: LayoutBuilder(builder: (context, constraints) {
        final faces = people.isEmpty ? null : _PeopleRow(people: people);
        // Faces sit between clock and weather while they take a quarter of
        // the panel at most; otherwise they get a line of their own.
        final inline = people.length * (_faceSize + _faceGap) <=
            constraints.maxWidth * 0.25;
        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.bottomLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: _ClockDisplay(dateLabel: dateLabel),
                ),
              ),
            ),
            if (faces != null && inline) ...[
              const SizedBox(width: YahkSpacing.x4),
              Padding(
                padding: const EdgeInsets.only(bottom: YahkSpacing.x1),
                child: faces,
              ),
            ],
            const SizedBox(width: YahkSpacing.x4),
            ConstrainedBox(
              constraints:
                  BoxConstraints(maxWidth: constraints.maxWidth * 0.45),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomRight,
                child: _WeatherDisplay(weather: weather),
              ),
            ),
          ],
        );
        if (faces == null || inline) return row;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [faces, const SizedBox(height: YahkSpacing.x4), row],
        );
      }),
    );
  }
}

const double _faceSize = 56;
const double _faceGap = YahkSpacing.x3;

/// Everyone in People, with a badge for where HA says they are.
class _PeopleRow extends StatelessWidget {
  final List<Person> people;
  const _PeopleRow({required this.people});

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: _faceGap,
        runSpacing: YahkSpacing.x2,
        children: [for (final p in people) _PersonFace(person: p)],
      );
}

class _PersonFace extends ConsumerWidget {
  final Person person;
  const _PersonFace({required this.person});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view =
        person.isLinked ? ref.watch(personViewProvider(person.id)) : null;
    return PersonAvatar(
      view: view ?? PersonView(person),
      size: _faceSize,
      presenceIcon: true,
    );
  }
}

class _ClockDisplay extends ConsumerStatefulWidget {
  final String? dateLabel;
  const _ClockDisplay({this.dateLabel});

  @override
  ConsumerState<_ClockDisplay> createState() => _ClockDisplayState();
}

class _ClockDisplayState extends ConsumerState<_ClockDisplay> {
  late Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      if (now.minute != _now.minute ||
          now.hour != _now.hour ||
          now.day != _now.day) {
        setState(() => _now = now);
      }
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final use24h = ref.watch(hubConfigProvider.select((c) => c.use24HourClock));
    final dateLabel = widget.dateLabel ??
        ref.watch(currentMemoryProvider.select((m) => m?.dateLabel));
    final timeStr = formatTime(_now, use24h);
    final dateStr = formatDateShort(_now);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          timeStr,
          style: const TextStyle(
            fontSize: _panelNumeralSize,
            fontWeight: FontWeight.w400,
            height: 1.0,
            shadows: _textShadows,
          ),
        ),
        const SizedBox(height: YahkSpacing.x1),
        Text(
          dateStr,
          style: TextStyle(
            fontSize: YahkFont.title,
            fontWeight: FontWeight.w500,
            color: Colors.white.withValues(alpha: 0.8),
            shadows: _textShadows,
          ),
        ),
        if (dateLabel != null) ...[
          const SizedBox(height: YahkSpacing.x1),
          Text(
            dateLabel,
            style: TextStyle(
              fontSize: YahkFont.body,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.7),
              shadows: _textShadows,
            ),
          ),
        ],
      ],
    );
  }
}

class _WeatherDisplay extends StatelessWidget {
  final dynamic weather;
  const _WeatherDisplay({this.weather});

  @override
  Widget build(BuildContext context) {
    if (weather == null) {
      return const Text(
        '--\u00B0',
        style: TextStyle(
          fontSize: _panelNumeralSize,
          fontWeight: FontWeight.w400,
          shadows: _textShadows,
        ),
      );
    }
    return GestureDetector(
      onTap: () => showDialog(
        context: context,
        builder: (_) => WeatherScreen(weather: weather),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                weatherIconForCondition(weather.condition),
                size: YahkIcon.xl,
                color: Colors.white70,
                shadows: _iconShadows,
              ),
              const SizedBox(width: YahkSpacing.x4),
              Text(
                '${weather.temperature.round()}\u00B0',
                style: const TextStyle(
                  fontSize: _panelNumeralSize,
                  fontWeight: FontWeight.w400,
                  shadows: _textShadows,
                ),
              ),
            ],
          ),
          if (weather.dailyForecast.isNotEmpty)
            Text(
              '${conditionLabel(weather.condition)} \u00B7 H:${weather.dailyForecast.first.high.round()}\u00B0 L:${weather.dailyForecast.first.low.round()}\u00B0',
              style: TextStyle(
                fontSize: YahkFont.titleLg,
                fontWeight: FontWeight.w500,
                color: Colors.white.withValues(alpha: 0.6),
                shadows: _textShadows,
              ),
            ),
        ],
      ),
    );
  }
}

class _TimerPill extends StatelessWidget {
  final dynamic timerService;
  final VoidCallback onTap;
  const _TimerPill({required this.timerService, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
            padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x4, vertical: YahkSpacing.x3),
            decoration: BoxDecoration(
              color: timerService.hasActiveTimers
                  ? const Color(0xFF646CFF).withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(12),
              border: timerService.hasActiveTimers
                  ? Border.all(color: const Color(0xFF646CFF).withValues(alpha: 0.5))
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.timer, size: YahkIcon.sm,
                    color: timerService.hasActiveTimers
                        ? const Color(0xFF646CFF)
                        : Colors.white70),
                const SizedBox(width: YahkSpacing.x2),
                Text(
                  timerService.hasActiveTimers
                      ? timerService.statusLabel
                      : 'Set a timer',
                  style: const TextStyle(fontSize: YahkFont.caption, color: Colors.white70),
                ),
              ],
            ),
      ),
    );
  }
}

class _NowPlayingPill extends ConsumerStatefulWidget {
  final VoidCallback? onTap;
  const _NowPlayingPill({this.onTap});

  @override
  ConsumerState<_NowPlayingPill> createState() => _NowPlayingPillState();
}

class _NowPlayingPillState extends ConsumerState<_NowPlayingPill> {
  @override
  Widget build(BuildContext context) {
    final playerId = ref.watch(musicTargetProvider(true));
    final entries = ref
        .watch(musicDestinationsProvider)
        .destinations
        .where((e) => e.value.hasTrack)
        .toList();

    if (entries.isEmpty) return const SizedBox.shrink();

    final entry = entries.firstWhere(
      (e) => e.key == playerId,
      orElse: () => entries.first,
    );
    final entryIndex = entries.indexOf(entry);
    final state = entry.value;
    final track = state.currentTrack!;

    final bool multiPlayer = entries.length > 1;

    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Previous player tap zone
            if (multiPlayer)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final prev = (entryIndex - 1 + entries.length) % entries.length;
                  ref.read(selectedPlayerProvider.notifier).state = entries[prev].key;
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 6, right: 2),
                  child: Center(
                    child: Icon(Icons.chevron_left, size: YahkIcon.md,
                        color: Colors.white.withValues(alpha: 0.4)),
                  ),
                ),
              ),

            // Main pill content — taps navigate to media screen
            GestureDetector(
              onTap: widget.onTap,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    multiPlayer ? YahkSpacing.x1 : YahkSpacing.x3, YahkSpacing.x3, multiPlayer ? YahkSpacing.x1 : YahkSpacing.x3, YahkSpacing.x3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Album art
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: track.imageUrl != null
                          ? Image.network(
                              track.imageUrl!,
                              width: YahkSpacing.x20,
                              height: YahkSpacing.x20,
                              cacheWidth: 160,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                width: YahkSpacing.x20,
                                height: YahkSpacing.x20,
                                color: Colors.white.withValues(alpha: 0.1),
                                child: const Icon(Icons.music_note,
                                    color: Colors.white38, size: YahkSpacing.x10),
                              ),
                            )
                          : Container(
                              width: YahkSpacing.x20,
                              height: YahkSpacing.x20,
                              color: Colors.white.withValues(alpha: 0.1),
                              child: const Icon(Icons.music_note,
                                  color: Colors.white38, size: YahkSpacing.x10),
                            ),
                    ),
                    const SizedBox(width: YahkSpacing.x4),
                    // Track info
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            state.activeZoneName ?? '',
                            style: TextStyle(
                              fontSize: YahkFont.body,
                              color: Colors.white.withValues(alpha: 0.5),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: YahkSpacing.x1),
                          Text(
                            track.title,
                            style: const TextStyle(
                                fontSize: YahkFont.title, fontWeight: FontWeight.w500),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            track.artist,
                            style: TextStyle(
                              fontSize: YahkFont.bodyLg,
                              color: Colors.white.withValues(alpha: 0.6),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Next player tap zone
            if (multiPlayer)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final next = (entryIndex + 1) % entries.length;
                  ref.read(selectedPlayerProvider.notifier).state = entries[next].key;
                },
                child: Padding(
                  padding: const EdgeInsets.only(left: 2, right: 6),
                  child: Center(
                    child: Icon(Icons.chevron_right, size: YahkIcon.md,
                        color: Colors.white.withValues(alpha: 0.4)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChevronOverlay extends StatefulWidget {
  final VoidCallback? onSkipForward;
  final VoidCallback? onSkipBack;
  const _ChevronOverlay({this.onSkipForward, this.onSkipBack});

  @override
  State<_ChevronOverlay> createState() => _ChevronOverlayState();
}

class _ChevronOverlayState extends State<_ChevronOverlay> {
  bool _visible = false;
  Timer? _showTimer;

  @override
  void initState() {
    super.initState();
    _resetTimer();
  }

  @override
  void dispose() {
    _showTimer?.cancel();
    super.dispose();
  }

  void _resetTimer() {
    _showTimer?.cancel();
    if (_visible) setState(() => _visible = false);
    _showTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !_visible,
      child: Stack(
        children: [
          Positioned(
            left: YahkSpacing.x2,
            top: 0,
            bottom: 0,
            child: Center(
              child: AnimatedOpacity(
                opacity: _visible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: GestureDetector(
                  onTap: widget.onSkipBack,
                  child: Container(
                    padding: const EdgeInsets.all(YahkSpacing.x3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.chevron_left,
                        color: Colors.white.withValues(alpha: 0.4), size: YahkIcon.lg),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: YahkSpacing.x2,
            top: 0,
            bottom: 0,
            child: Center(
              child: AnimatedOpacity(
                opacity: _visible ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: GestureDetector(
                  onTap: widget.onSkipForward,
                  child: Container(
                    padding: const EdgeInsets.all(YahkSpacing.x3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.chevron_right,
                        color: Colors.white.withValues(alpha: 0.4), size: YahkIcon.lg),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
