import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../utils/time_format.dart';
import 'calendar_layout.dart';
import 'calendar_widgets.dart';
import 'models.dart';

/// Display mode within the side-by-side People view.
enum PeopleViewLayout {
  /// Skylight-style glanceable vertical cards per person, no empty hour gaps.
  cards('Cards', Icons.view_column_rounded),

  /// Shared 24-hour timeline aligned horizontally across people.
  timeline('Timeline', Icons.schedule_rounded);

  const PeopleViewLayout(this.label, this.icon);
  final String label;
  final IconData icon;
}

const _minColumnWidth = 240.0;
const _nowLeadHours = 2;
const _bandMaxRows = 3;

/// Skylight-style side-by-side per-person (per-calendar) view for a single day.
///
/// Each visible calendar source gets its own color-coded column with avatar,
/// event count, and quick-add `+` button (for writable Home Assistant
/// calendars). Supports both glanceable [PeopleViewLayout.cards] (default) and
/// hour-aligned [PeopleViewLayout.timeline].
class CalendarPeopleView extends StatefulWidget {
  const CalendarPeopleView({
    super.key,
    required this.day,
    required this.sources,
    required this.events,
    required this.ctx,
    this.initialLayout = PeopleViewLayout.cards,
  });

  final DateTime day;
  final List<CalendarSource> sources;
  final List<CalendarEvent> events;
  final CalendarViewContext ctx;
  final PeopleViewLayout initialLayout;

  @override
  State<CalendarPeopleView> createState() => _CalendarPeopleViewState();
}

class _CalendarPeopleViewState extends State<CalendarPeopleView> {
  late PeopleViewLayout _layout;
  late final ScrollController _timelineScroll;

  @override
  void initState() {
    super.initState();
    _layout = widget.initialLayout;
    final hour = widget.day == widget.ctx.today
        ? math.max(0, widget.ctx.now.hour - _nowLeadHours)
        : 7;
    _timelineScroll = ScrollController(
      initialScrollOffset: hour * CalendarSizes.hourHeight,
    );
  }

  @override
  void dispose() {
    _timelineScroll.dispose();
    super.dispose();
  }

  Map<String, List<CalendarEvent>> _eventsBySource() {
    final dayEvents = eventsOnDay(widget.events, widget.day);
    final grouped = <String, List<CalendarEvent>>{
      for (final s in widget.sources) s.id: <CalendarEvent>[],
    };
    for (final e in dayEvents) {
      grouped[e.sourceId]?.add(e);
    }
    return grouped;
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.sources;
    if (sources.isEmpty) {
      return _AllHiddenEmpty(colors: CalendarColors.of(context));
    }

    final bySource = _eventsBySource();
    final totalEvents = bySource.values.fold<int>(0, (sum, l) => sum + l.length);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SubBar(
          day: widget.day,
          today: widget.ctx.today,
          sourceCount: sources.length,
          totalEvents: totalEvents,
          layout: _layout,
          onLayoutChanged: (l) => setState(() => _layout = l),
        ),
        Divider(height: 1, color: CalendarColors.of(context).divider),
        Expanded(
          child: _layout == PeopleViewLayout.cards
              ? _buildCardsLayout(context, sources, bySource)
              : _buildTimelineLayout(context, sources, bySource),
        ),
      ],
    );
  }

  Widget _buildCardsLayout(
    BuildContext context,
    List<CalendarSource> sources,
    Map<String, List<CalendarEvent>> bySource,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final needsScroll = sources.length * _minColumnWidth > constraints.maxWidth;
        final colWidth = needsScroll
            ? _minColumnWidth
            : constraints.maxWidth / sources.length;

        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < sources.length; i++)
              SizedBox(
                width: colWidth,
                child: _PersonCardColumn(
                  source: sources[i],
                  day: widget.day,
                  events: bySource[sources[i].id] ?? const [],
                  ctx: widget.ctx,
                  showLeftBorder: i > 0,
                ),
              ),
          ],
        );

        if (!needsScroll) return row;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: row,
        );
      },
    );
  }

  Widget _buildTimelineLayout(
    BuildContext context,
    List<CalendarSource> sources,
    Map<String, List<CalendarEvent>> bySource,
  ) {
    final allDayBySource = <String, List<CalendarEvent>>{
      for (final s in sources)
        s.id: (bySource[s.id] ?? const []).where(inAllDayBand).toList(),
    };
    final maxAllDay = allDayBySource.values.fold<int>(
      0,
      (m, list) => math.max(m, list.length),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = math.max(0.0, constraints.maxWidth - CalendarSizes.gutter);
        final needsScroll = sources.length * _minColumnWidth > available;
        final colWidth = needsScroll ? _minColumnWidth : available / sources.length;
        final totalWidth = CalendarSizes.gutter + colWidth * sources.length;

        final content = SizedBox(
          width: totalWidth,
          child: Column(
            children: [
              // Sticky person headers
              Row(
                children: [
                  const SizedBox(width: CalendarSizes.gutter),
                  for (var i = 0; i < sources.length; i++)
                    SizedBox(
                      width: colWidth,
                      child: _PersonColumnHeader(
                        source: sources[i],
                        day: widget.day,
                        eventCount: (bySource[sources[i].id] ?? const []).length,
                        ctx: widget.ctx,
                        showLeftBorder: i > 0,
                        compact: true,
                      ),
                    ),
                ],
              ),
              if (maxAllDay > 0)
                _TimelineAllDayBand(
                  sources: sources,
                  allDayBySource: allDayBySource,
                  colWidth: colWidth,
                  day: widget.day,
                  ctx: widget.ctx,
                ),
              Divider(height: 1, color: CalendarColors.of(context).divider),
              // Scrollable 24-hour grid
              Expanded(
                child: SingleChildScrollView(
                  controller: _timelineScroll,
                  child: SizedBox(
                    height: 24 * CalendarSizes.hourHeight,
                    child: Stack(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _hourGutter(context),
                            for (final s in sources)
                              SizedBox(
                                width: colWidth,
                                child: _PersonTimelineColumn(
                                  source: s,
                                  day: widget.day,
                                  events: bySource[s.id] ?? const [],
                                  colWidth: colWidth,
                                  ctx: widget.ctx,
                                ),
                              ),
                          ],
                        ),
                        if (widget.day == widget.ctx.today)
                          ..._nowMarker(context, colWidth * sources.length),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        if (!needsScroll) return content;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: content,
        );
      },
    );
  }

  Widget _hourGutter(BuildContext context) => SizedBox(
        width: CalendarSizes.gutter,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var h = 1; h < 24; h++)
              Positioned(
                top: h * CalendarSizes.hourHeight - CalendarSizes.hourLabelLift,
                right: YahkSpacing.x2,
                width: CalendarSizes.gutterLabelWidth,
                child: Text(
                  hourLabel(h, widget.ctx.use24h),
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: CalendarType.hourLabel,
                    color: CalendarColors.of(context).textDim,
                  ),
                ),
              ),
          ],
        ),
      );

  List<Widget> _nowMarker(BuildContext context, double columnsWidth) {
    final now = widget.ctx.now;
    final top = (now.hour * 60 + now.minute) * CalendarSizes.hourHeight / 60;
    final time = formatTime(
      now,
      widget.ctx.use24h,
    ).replaceAll(RegExp(r' [AP]M$'), '');
    final colors = CalendarColors.of(context);
    return [
      Positioned(
        top: top - CalendarSizes.nowLine / 2,
        left: CalendarSizes.gutter,
        width: columnsWidth,
        height: CalendarSizes.nowLine,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.nowLine,
            boxShadow: CalendarShadows.nowLine,
          ),
        ),
      ),
      Positioned(
        top: top - CalendarSizes.nowLabelHeight / 2,
        left: YahkSpacing.x1,
        width: CalendarSizes.nowLabelWidth,
        height: CalendarSizes.nowLabelHeight,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.accent,
            borderRadius: BorderRadius.circular(
              CalendarSizes.nowLabelHeight / 2,
            ),
          ),
          child: Text(
            time,
            style: TextStyle(
              fontSize: YahkFont.label,
              fontWeight: FontWeight.w700,
              color: colors.text,
            ),
          ),
        ),
      ),
    ];
  }
}

class _SubBar extends StatelessWidget {
  const _SubBar({
    required this.day,
    required this.today,
    required this.sourceCount,
    required this.totalEvents,
    required this.layout,
    required this.onLayoutChanged,
  });

  final DateTime day;
  final DateTime today;
  final int sourceCount;
  final int totalEvents;
  final PeopleViewLayout layout;
  final ValueChanged<PeopleViewLayout> onLayoutChanged;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final isToday = day == today;
    final calWord = sourceCount == 1 ? 'calendar' : 'calendars';
    final evWord = totalEvents == 1 ? 'event' : 'events';

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x4,
        vertical: YahkSpacing.x2,
      ),
      child: Row(
        children: [
          if (isToday) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: YahkSpacing.x3,
                vertical: 3,
              ),
              decoration: ShapeDecoration(
                color: colors.accent.withValues(alpha: 0.22),
                shape: const StadiumBorder(),
              ),
              child: Text(
                'TODAY',
                style: TextStyle(
                  fontSize: CalendarType.weekday - 1,
                  fontWeight: FontWeight.w700,
                  letterSpacing: CalendarType.capsTracking,
                  color: colors.accentText,
                ),
              ),
            ),
            const SizedBox(width: YahkSpacing.x3),
          ],
          Expanded(
            child: Text(
              '$sourceCount $calWord · $totalEvents $evWord',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: CalendarType.blockMeta,
                fontWeight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: colors.segmentTrack,
              borderRadius: BorderRadius.circular(20),
            ),
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in PeopleViewLayout.values)
                  _ModeChip(
                    mode: mode,
                    selected: mode == layout,
                    onTap: () => onLayoutChanged(mode),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final PeopleViewLayout mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    return Material(
      textStyle: CalendarType.of(context),
      color: selected ? colors.accent : Colors.transparent,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                mode.icon,
                size: 16,
                color: selected ? colors.text : colors.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                mode.label,
                style: TextStyle(
                  fontSize: CalendarType.blockMeta,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? colors.text : colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PersonColumnHeader extends StatelessWidget {
  const _PersonColumnHeader({
    required this.source,
    required this.day,
    required this.eventCount,
    required this.ctx,
    required this.showLeftBorder,
    this.compact = false,
  });

  final CalendarSource source;
  final DateTime day;
  final int eventCount;
  final CalendarViewContext ctx;
  final bool showLeftBorder;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final fill = ctx.fillOf(source.id);
    final name = ctx.nameOf(source.id);
    final canAdd = ctx.canCreateOnSource(source.id);
    final subtitle = eventCount == 0
        ? 'Free'
        : eventCount == 1
            ? '1 event'
            : '$eventCount events';

    return Container(
      decoration: BoxDecoration(
        color: fill.withValues(alpha: 0.11),
        border: Border(
          top: BorderSide(color: fill, width: 4),
          left: showLeftBorder
              ? BorderSide(color: colors.gridLine)
              : BorderSide.none,
          bottom: BorderSide(color: colors.divider),
        ),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: YahkSpacing.x3,
        vertical: compact ? YahkSpacing.x2 : YahkSpacing.x3,
      ),
      child: Row(
        children: [
          SourceAvatar(
            name: name,
            fill: fill,
            size: compact ? 34 : CalendarSizes.agendaAvatar,
          ),
          const SizedBox(width: YahkSpacing.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact
                        ? CalendarType.blockTitle
                        : CalendarType.agendaTitle - 1,
                    fontWeight: FontWeight.w700,
                    color: colors.text,
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: CalendarType.blockMeta - 1,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (canAdd)
            IconButton(
              tooltip: 'Add event to $name',
              style: IconButton.styleFrom(
                backgroundColor: fill.withValues(alpha: 0.24),
                foregroundColor: colors.text,
                fixedSize: Size.square(compact ? 34 : 40),
                padding: EdgeInsets.zero,
              ),
              iconSize: compact ? 18 : 20,
              icon: const Icon(Icons.add),
              onPressed: () =>
                  ctx.onCreateEvent!(day, null, sourceId: source.id),
            ),
        ],
      ),
    );
  }
}

class _PersonCardColumn extends StatelessWidget {
  const _PersonCardColumn({
    required this.source,
    required this.day,
    required this.events,
    required this.ctx,
    required this.showLeftBorder,
  });

  final CalendarSource source;
  final DateTime day;
  final List<CalendarEvent> events;
  final CalendarViewContext ctx;
  final bool showLeftBorder;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final allDay = events.where(inAllDayBand).toList();
    final timed = events.where((e) => !inAllDayBand(e)).toList();
    final fill = ctx.fillOf(source.id);
    final canAdd = ctx.canCreateOnSource(source.id);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: showLeftBorder
            ? Border(left: BorderSide(color: colors.gridLine))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PersonColumnHeader(
            source: source,
            day: day,
            eventCount: events.length,
            ctx: ctx,
            showLeftBorder: false,
          ),
          Expanded(
            child: events.isEmpty
                ? _EmptyPersonColumn(
                    fill: fill,
                    sourceName: ctx.nameOf(source.id),
                    onAdd: canAdd
                        ? () => ctx.onCreateEvent!(
                              day,
                              null,
                              sourceId: source.id,
                            )
                        : null,
                  )
                : ListView(
                    padding: const EdgeInsets.all(YahkSpacing.x3),
                    children: [
                      for (final e in allDay)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: _PersonAllDayCard(event: e, ctx: ctx),
                        ),
                      if (allDay.isNotEmpty && timed.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: Divider(height: 1, color: colors.divider),
                        ),
                      for (final e in timed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: _PersonEventCard(event: e, ctx: ctx),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _EmptyPersonColumn extends StatelessWidget {
  const _EmptyPersonColumn({
    required this.fill,
    required this.sourceName,
    this.onAdd,
  });

  final Color fill;
  final String sourceName;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(YahkSpacing.x4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.event_available_outlined,
              size: 30,
              color: colors.textFaint,
            ),
            const SizedBox(height: YahkSpacing.x2),
            Text(
              'Free all day',
              style: TextStyle(
                fontSize: CalendarType.blockTitle,
                color: colors.textDim,
              ),
            ),
            if (onAdd != null) ...[
              const SizedBox(height: YahkSpacing.x3),
              OutlinedButton.icon(
                onPressed: onAdd,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.text,
                  side: BorderSide(color: fill.withValues(alpha: 0.6)),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: YahkSpacing.x4,
                    vertical: YahkSpacing.x2,
                  ),
                ),
                icon: const Icon(Icons.add, size: 18),
                label: const Text(
                  'Add event',
                  style: TextStyle(
                    fontFamily: CalendarType.family,
                    fontSize: CalendarType.blockMeta,
                    fontWeight: FontWeight.w600,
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

class _PersonAllDayCard extends StatelessWidget {
  const _PersonAllDayCard({required this.event, required this.ctx});

  final CalendarEvent event;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final fill = ctx.fillOf(event.sourceId);
    final colors = CalendarColors.of(context);
    final fg = event.tentative ? colors.text : colors.onFill;
    final card = Material(
      textStyle: CalendarType.of(context),
      color: event.tentative ? context.yahkColors.canvas : fill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(CalendarRadii.bar),
        side: event.tentative
            ? BorderSide(color: fill, width: CalendarSizes.outline)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(CalendarRadii.bar),
        onTap: () => ctx.openEvent(context, event),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: YahkSpacing.x3,
            vertical: YahkSpacing.x2 + 2,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  event.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: CalendarType.bar,
                    fontWeight: FontWeight.w600,
                    fontStyle:
                        event.tentative ? FontStyle.italic : FontStyle.normal,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(width: YahkSpacing.x2),
              Text(
                'All day',
                style: TextStyle(
                  fontSize: CalendarType.blockMeta - 2,
                  fontWeight: FontWeight.w600,
                  color: fg.withValues(alpha: 0.78),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!ctx.isPast(event)) return card;
    return Opacity(opacity: CalendarColors.pastOpacity, child: card);
  }
}

class _PersonEventCard extends StatelessWidget {
  const _PersonEventCard({required this.event, required this.ctx});

  final CalendarEvent event;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final fill = ctx.fillOf(event.sourceId);
    final isNow = ctx.isNow(event);
    final timeStr = eventTimeLabel(event, ctx.use24h);
    final location = event.location;

    final card = Material(
      textStyle: CalendarType.of(context),
      color: isNow ? colors.nowTint : colors.card,
      borderRadius: BorderRadius.circular(CalendarRadii.card - 4),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => ctx.openEvent(context, event),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: fill),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: YahkSpacing.x3,
                    vertical: YahkSpacing.x3,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              timeStr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: CalendarType.blockMeta,
                                fontWeight: FontWeight.w600,
                                color: isNow
                                    ? colors.accentText
                                    : colors.textMuted,
                              ),
                            ),
                          ),
                          if (isNow)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: ShapeDecoration(
                                color: colors.accent,
                                shape: const StadiumBorder(),
                              ),
                              child: Text(
                                'NOW',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: colors.text,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        event.summary,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: CalendarType.blockTitle + 1,
                          fontWeight: FontWeight.w600,
                          height: CalendarType.blockLineHeight,
                          fontStyle: event.tentative
                              ? FontStyle.italic
                              : FontStyle.normal,
                          color: colors.text,
                        ),
                      ),
                      if (location != null && location.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              size: 14,
                              color: colors.textDim,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                location,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: CalendarType.blockMeta - 1,
                                  color: colors.textDim,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!ctx.isPast(event)) return card;
    return Opacity(opacity: CalendarColors.pastOpacity, child: card);
  }
}

class _TimelineAllDayBand extends StatelessWidget {
  const _TimelineAllDayBand({
    required this.sources,
    required this.allDayBySource,
    required this.colWidth,
    required this.day,
    required this.ctx,
  });

  final List<CalendarSource> sources;
  final Map<String, List<CalendarEvent>> allDayBySource;
  final double colWidth;
  final DateTime day;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.divider)),
      ),
      padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: CalendarSizes.gutter,
            child: Padding(
              padding: const EdgeInsets.only(top: 6, right: YahkSpacing.x2),
              child: Text(
                'All day',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: CalendarType.hourLabel - 1,
                  color: colors.textDim,
                ),
              ),
            ),
          ),
          for (final s in sources)
            SizedBox(
              width: colWidth,
              child: _allDayCell(context, allDayBySource[s.id] ?? const []),
            ),
        ],
      ),
    );
  }

  Widget _allDayCell(BuildContext context, List<CalendarEvent> list) {
    final colors = CalendarColors.of(context);
    final shown = list.take(_bandMaxRows).toList();
    final overflow = list.length - shown.length;
    return Container(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: colors.gridLine)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: CalendarSizes.blockGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: _TimelineBandBar(event: e, ctx: ctx),
            ),
          if (overflow > 0)
            GestureDetector(
              onTap: () => ctx.openDay(context, day, list),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  '+$overflow more',
                  style: TextStyle(
                    fontSize: CalendarType.monthMore,
                    fontWeight: FontWeight.w600,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TimelineBandBar extends StatelessWidget {
  const _TimelineBandBar({required this.event, required this.ctx});

  final CalendarEvent event;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final fill = ctx.fillOf(event.sourceId);
    final colors = CalendarColors.of(context);
    final bar = GestureDetector(
      onTap: () => ctx.openEvent(context, event),
      child: Container(
        height: CalendarSizes.bandBar,
        padding: const EdgeInsets.symmetric(horizontal: YahkSpacing.x3),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(
          color: event.tentative ? context.yahkColors.canvas : fill,
          border: event.tentative
              ? Border.all(color: fill, width: CalendarSizes.outline)
              : null,
          borderRadius: BorderRadius.circular(CalendarRadii.bar),
        ),
        child: Text(
          event.summary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: CalendarType.bar,
            fontWeight: FontWeight.w600,
            fontStyle: event.tentative ? FontStyle.italic : FontStyle.normal,
            color: event.tentative ? colors.text : colors.onFill,
          ),
        ),
      ),
    );
    if (!ctx.isPast(event)) return bar;
    return Opacity(opacity: CalendarColors.pastOpacity, child: bar);
  }
}

class _PersonTimelineColumn extends StatelessWidget {
  const _PersonTimelineColumn({
    required this.source,
    required this.day,
    required this.events,
    required this.colWidth,
    required this.ctx,
  });

  final CalendarSource source;
  final DateTime day;
  final List<CalendarEvent> events;
  final double colWidth;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final slots = layoutDay(events, day);
    const pxPerMinute = CalendarSizes.hourHeight / 60;
    final canAdd = ctx.canCreateOnSource(source.id);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: day == ctx.today ? colors.todayTint.withValues(alpha: 0.06) : null,
        border: Border(left: BorderSide(color: colors.gridLine)),
      ),
      child: Stack(
        children: [
          if (canAdd)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapUp: (details) {
                  final hour =
                      (details.localPosition.dy / CalendarSizes.hourHeight)
                          .floor()
                          .clamp(0, 23);
                  ctx.onCreateEvent!(
                    day,
                    TimeOfDay(hour: hour, minute: 0),
                    sourceId: source.id,
                  );
                },
              ),
            ),
          for (var h = 1; h < 24; h++)
            Positioned(
              top: h * CalendarSizes.hourHeight,
              left: 0,
              right: 0,
              child: Divider(height: 1, color: colors.gridLine),
            ),
          for (final slot in slots)
            Positioned(
              top: slot.startMinute * pxPerMinute + 1,
              height: (slot.endMinute - slot.startMinute) * pxPerMinute - 2,
              left:
                  colWidth * slot.column / slot.columns + CalendarSizes.blockGap,
              width: colWidth / slot.columns - 2 * CalendarSizes.blockGap,
              child: _TimelineEventBlock(
                event: slot.event,
                ctx: ctx,
                height: (slot.endMinute - slot.startMinute) * pxPerMinute - 2,
              ),
            ),
        ],
      ),
    );
  }
}

class _TimelineEventBlock extends StatelessWidget {
  const _TimelineEventBlock({
    required this.event,
    required this.ctx,
    required this.height,
  });

  final CalendarEvent event;
  final CalendarViewContext ctx;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fill = ctx.fillOf(event.sourceId);
    final colors = CalendarColors.of(context);
    final text = event.tentative ? colors.text : colors.onFill;
    final lines = math.max(
      1,
      ((height - 2 * CalendarSizes.blockPadV) /
              (CalendarType.blockTitle * CalendarType.blockLineHeight))
          .floor(),
    );
    final location = event.location;

    final block = GestureDetector(
      onTap: () => ctx.openEvent(context, event),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: CalendarSizes.blockPadH,
          vertical: height < CalendarSizes.hourHeight / 2
              ? CalendarSizes.blockPadVTight
              : CalendarSizes.blockPadV,
        ),
        decoration: BoxDecoration(
          color: event.tentative ? context.yahkColors.canvas : fill,
          border: event.tentative
              ? Border.all(color: fill, width: CalendarSizes.outline)
              : null,
          borderRadius: BorderRadius.circular(CalendarRadii.block),
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: event.summary,
                style: const TextStyle(
                  fontSize: CalendarType.blockTitle,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (lines > 1)
                TextSpan(
                  text: '\n${eventTimeLabel(event, ctx.use24h)}',
                  style: const TextStyle(fontSize: CalendarType.blockMeta),
                ),
              if (lines > 2 && location != null && location.isNotEmpty)
                TextSpan(
                  text: '\n$location',
                  style: const TextStyle(fontSize: CalendarType.blockMeta),
                ),
            ],
          ),
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            height: CalendarType.blockLineHeight,
            color: text,
            fontStyle: event.tentative ? FontStyle.italic : FontStyle.normal,
          ),
        ),
      ),
    );
    if (!ctx.isPast(event)) return block;
    return Opacity(opacity: CalendarColors.pastOpacity, child: block);
  }
}

class _AllHiddenEmpty extends StatelessWidget {
  const _AllHiddenEmpty({required this.colors});

  final CalendarColors colors;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: YahkSpacing.allX6,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.visibility_off_outlined,
                size: 40,
                color: colors.textFaint,
              ),
              const SizedBox(height: YahkSpacing.x3),
              Text(
                'All calendars are hidden',
                style: TextStyle(
                  fontSize: CalendarType.agendaTitle,
                  fontWeight: FontWeight.w600,
                  color: colors.text,
                ),
              ),
              const SizedBox(height: YahkSpacing.x2),
              Text(
                'Tap a calendar pill above to show its column.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: CalendarType.blockTitle,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
}
