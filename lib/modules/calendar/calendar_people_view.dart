import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../services/people.dart';
import '../../utils/time_format.dart';
import '../../widgets/person_avatar.dart';
import 'calendar_layout.dart';
import 'calendar_providers.dart';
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

/// One column of the People view: a person and every visible source of
/// theirs, or a single source that belongs to nobody.
class PeopleColumn {
  const PeopleColumn({this.person, required this.sources});

  /// Null for an unassigned source.
  final PersonView? person;

  /// In source order; never empty.
  final List<CalendarSource> sources;

  bool contains(String sourceId) => sources.any((s) => s.id == sourceId);

  String nameOf(CalendarViewContext ctx) {
    final name = person?.name.trim() ?? '';
    return name.isNotEmpty ? name : ctx.nameOf(sources.first.id);
  }

  Color fillOf(CalendarViewContext ctx) => person == null
      ? ctx.fillOf(sources.first.id)
      : CalendarColors.fill(Color(person!.color));

  /// Where the column's quick-add creates: its first writable source.
  String? createSourceId(CalendarViewContext ctx) {
    for (final s in sources) {
      if (ctx.canCreateOnSource(s.id)) return s.id;
    }
    return null;
  }
}

/// One column per person who owns a visible source, in the order their
/// first source appears, and one per source without a known person.
List<PeopleColumn> peopleColumns(
  List<CalendarSource> sources,
  Map<String, PersonView> people,
) {
  final byKey = <String, List<CalendarSource>>{};
  for (final s in sources) {
    final key = people.containsKey(s.personId) ? s.personId : 'source:${s.id}';
    (byKey[key] ??= []).add(s);
  }
  return [
    for (final MapEntry(:key, :value) in byKey.entries)
      PeopleColumn(person: people[key], sources: value),
  ];
}

/// Skylight-style side-by-side per-person view for a single day.
///
/// Each person gets one colour-coded column holding all of their visible
/// calendars, with avatar, event count, and quick-add `+` (for writable Home
/// Assistant calendars); a calendar with no person keeps a column of its own.
/// An event on several people's calendars is drawn once: across their columns
/// in [PeopleViewLayout.timeline] where they are adjacent, and marked as
/// shared in each column in [PeopleViewLayout.cards].
class CalendarPeopleView extends StatefulWidget {
  const CalendarPeopleView({
    super.key,
    required this.day,
    required this.sources,
    required this.events,
    required this.ctx,
    this.people = const {},
    this.initialLayout = PeopleViewLayout.cards,
  });

  final DateTime day;
  final List<CalendarSource> sources;
  final List<CalendarEvent> events;
  final CalendarViewContext ctx;

  /// The people [sources] point at, by person id.
  final Map<String, PersonView> people;
  final PeopleViewLayout initialLayout;

  @override
  State<CalendarPeopleView> createState() => _CalendarPeopleViewState();
}

/// An event's place in the view: the columns it shows in.
typedef _Placed = ({SharedEvent item, List<int> columns});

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

  List<_Placed> _place(List<PeopleColumn> columns) {
    final ctx = widget.ctx;
    final items = groupSharedEvents(
      eventsOnDay(widget.events, widget.day),
      prefer: (e) => ctx.writableSourceIds.contains(e.sourceId),
    );
    return [
      for (final item in items)
        (
          item: item,
          columns: [
            for (var i = 0; i < columns.length; i++)
              if (item.sourceIds.any(columns[i].contains)) i,
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.sources;
    if (sources.isEmpty) {
      return _AllHiddenEmpty(colors: CalendarColors.of(context));
    }

    final columns = peopleColumns(sources, widget.people);
    final placed = _place(columns).where((p) => p.columns.isNotEmpty).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SubBar(
          day: widget.day,
          today: widget.ctx.today,
          sourceCount: sources.length,
          totalEvents: placed.length,
          layout: _layout,
          onLayoutChanged: (l) => setState(() => _layout = l),
        ),
        Divider(height: 1, color: CalendarColors.of(context).divider),
        Expanded(
          child: _layout == PeopleViewLayout.cards
              ? _buildCardsLayout(context, columns, placed)
              : _buildTimelineLayout(context, columns, placed),
        ),
      ],
    );
  }

  /// The other columns' names, for an event that shows in [column].
  List<String> _sharedWith(
    List<PeopleColumn> columns,
    _Placed p,
    int column,
  ) => [
    for (final i in p.columns)
      if (i != column) columns[i].nameOf(widget.ctx),
  ];

  Widget _buildCardsLayout(
    BuildContext context,
    List<PeopleColumn> columns,
    List<_Placed> placed,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final needsScroll = columns.length * _minColumnWidth > constraints.maxWidth;
        final colWidth = needsScroll
            ? _minColumnWidth
            : constraints.maxWidth / columns.length;

        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < columns.length; i++)
              SizedBox(
                width: colWidth,
                child: _PersonCardColumn(
                  column: columns[i],
                  day: widget.day,
                  events: [
                    for (final p in placed)
                      if (p.columns.contains(i))
                        (
                          event: p.item.event,
                          sharedWith: _sharedWith(columns, p, i),
                        ),
                  ],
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
    List<PeopleColumn> columns,
    List<_Placed> placed,
  ) {
    final ctx = widget.ctx;
    final band = placed.where((p) => inAllDayBand(p.item.event)).toList();
    final timed = placed.where((p) => !inAllDayBand(p.item.event)).toList();

    // All-day: a run of adjacent columns sharing an event gets one bar
    // across them; the rest stay in their column's cell.
    final bandSpans = <({_Placed p, int first, int last})>[];
    final bandCells = [for (final _ in columns) <_ShownEvent>[]];
    for (final p in band) {
      for (final run in _runs(p.columns, (_, _) => true)) {
        if (run.length > 1) {
          bandSpans.add((p: p, first: run.first, last: run.last));
        } else {
          bandCells[run.first].add(
            (event: p.item.event, sharedWith: _sharedWith(columns, p, run.first)),
          );
        }
      }
    }

    // Timed: each column lays out every event it shows, so a shared event
    // keeps its room in each; a run of adjacent columns where it sits in the
    // touching lanes is drawn as one block across them.
    final slots = [
      for (var i = 0; i < columns.length; i++)
        {
          for (final s in layoutDay([
            for (final p in timed)
              if (p.columns.contains(i)) p.item.event,
          ], widget.day))
            s.event: s,
        },
    ];
    final timedSpans = <({_Placed p, int first, int last})>[];
    final columnBlocks = [for (final _ in columns) <_ShownSlot>[]];
    for (final p in timed) {
      final e = p.item.event;
      if (!p.columns.every((i) => slots[i].containsKey(e))) continue;
      final runs = _runs(p.columns, (a, b) {
        final sa = slots[a][e]!;
        final sb = slots[b][e]!;
        return sa.column == sa.columns - 1 && sb.column == 0;
      });
      for (final run in runs) {
        if (run.length > 1) {
          timedSpans.add((p: p, first: run.first, last: run.last));
        } else {
          columnBlocks[run.first].add(
            (slot: slots[run.first][e]!, sharedWith: _sharedWith(columns, p, run.first)),
          );
        }
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = math.max(0.0, constraints.maxWidth - CalendarSizes.gutter);
        final needsScroll = columns.length * _minColumnWidth > available;
        final colWidth = needsScroll ? _minColumnWidth : available / columns.length;
        final totalWidth = CalendarSizes.gutter + colWidth * columns.length;
        const pxPerMinute = CalendarSizes.hourHeight / 60;

        final content = SizedBox(
          width: totalWidth,
          child: Column(
            children: [
              // Sticky person headers
              Row(
                children: [
                  const SizedBox(width: CalendarSizes.gutter),
                  for (var i = 0; i < columns.length; i++)
                    SizedBox(
                      width: colWidth,
                      child: _PersonColumnHeader(
                        column: columns[i],
                        day: widget.day,
                        eventCount: placed.where((p) => p.columns.contains(i)).length,
                        ctx: ctx,
                        showLeftBorder: i > 0,
                        compact: true,
                      ),
                    ),
                ],
              ),
              if (band.isNotEmpty)
                _TimelineAllDayBand(
                  spans: [
                    for (final s in bandSpans)
                      (event: s.p.item.event, first: s.first, last: s.last),
                  ],
                  cells: bandCells,
                  colWidth: colWidth,
                  day: widget.day,
                  ctx: ctx,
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
                            for (var i = 0; i < columns.length; i++)
                              SizedBox(
                                width: colWidth,
                                child: _PersonTimelineColumn(
                                  column: columns[i],
                                  day: widget.day,
                                  blocks: columnBlocks[i],
                                  colWidth: colWidth,
                                  ctx: ctx,
                                ),
                              ),
                          ],
                        ),
                        for (final s in timedSpans)
                          _spanBlock(
                            slots[s.first][s.p.item.event]!,
                            slots[s.last][s.p.item.event]!,
                            s.first,
                            s.last,
                            colWidth,
                            pxPerMinute,
                          ),
                        if (widget.day == ctx.today)
                          ..._nowMarker(context, colWidth * columns.length),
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

  /// One block from [a]'s lane in column [first] to [b]'s in column [last].
  Widget _spanBlock(
    TimedSlot a,
    TimedSlot b,
    int first,
    int last,
    double colWidth,
    double pxPerMinute,
  ) {
    final left = CalendarSizes.gutter +
        first * colWidth +
        colWidth * a.column / a.columns +
        CalendarSizes.blockGap;
    final right = CalendarSizes.gutter +
        last * colWidth +
        colWidth * (b.column + 1) / b.columns -
        CalendarSizes.blockGap;
    final height = (a.endMinute - a.startMinute) * pxPerMinute - 2;
    return Positioned(
      top: a.startMinute * pxPerMinute + 1,
      height: height,
      left: left,
      width: right - left,
      child: _TimelineEventBlock(event: a.event, ctx: widget.ctx, height: height),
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

/// [columns] (ascending) split into runs of adjacent columns that [joins]
/// lets one drawing cross.
List<List<int>> _runs(List<int> columns, bool Function(int a, int b) joins) {
  final runs = <List<int>>[];
  for (final c in columns) {
    if (runs.isNotEmpty && runs.last.last == c - 1 && joins(runs.last.last, c)) {
      runs.last.add(c);
    } else {
      runs.add([c]);
    }
  }
  return runs;
}

/// An event as one column shows it, with the other columns it is in.
typedef _ShownEvent = ({CalendarEvent event, List<String> sharedWith});

/// A timed event's slot in one column, with the other columns it is in.
typedef _ShownSlot = ({TimedSlot slot, List<String> sharedWith});

/// "With Dad, Kid": who else an event in a column also belongs to.
String _withLabel(List<String> names) => 'With ${names.join(', ')}';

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
    required this.column,
    required this.day,
    required this.eventCount,
    required this.ctx,
    required this.showLeftBorder,
    this.compact = false,
  });

  final PeopleColumn column;
  final DateTime day;
  final int eventCount;
  final CalendarViewContext ctx;
  final bool showLeftBorder;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final fill = column.fillOf(ctx);
    final name = column.nameOf(ctx);
    final createOn = column.createSourceId(ctx);
    final avatarSize = compact ? 34.0 : CalendarSizes.agendaAvatar;
    final person = column.person;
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
          person == null
              ? SourceAvatar(name: name, fill: fill, size: avatarSize)
              : PersonAvatar(view: person, size: avatarSize),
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
          if (createOn != null)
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
              onPressed: () => ctx.onCreateEvent!(day, null, sourceId: createOn),
            ),
        ],
      ),
    );
  }
}

class _PersonCardColumn extends StatelessWidget {
  const _PersonCardColumn({
    required this.column,
    required this.day,
    required this.events,
    required this.ctx,
    required this.showLeftBorder,
  });

  final PeopleColumn column;
  final DateTime day;
  final List<_ShownEvent> events;
  final CalendarViewContext ctx;
  final bool showLeftBorder;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final allDay = events.where((e) => inAllDayBand(e.event)).toList();
    final timed = events.where((e) => !inAllDayBand(e.event)).toList();
    final createOn = column.createSourceId(ctx);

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
            column: column,
            day: day,
            eventCount: events.length,
            ctx: ctx,
            showLeftBorder: false,
          ),
          Expanded(
            child: events.isEmpty
                ? _EmptyPersonColumn(
                    fill: column.fillOf(ctx),
                    sourceName: column.nameOf(ctx),
                    onAdd: createOn != null
                        ? () => ctx.onCreateEvent!(
                              day,
                              null,
                              sourceId: createOn,
                            )
                        : null,
                  )
                : ListView(
                    padding: const EdgeInsets.all(YahkSpacing.x3),
                    children: [
                      for (final e in allDay)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: _PersonAllDayCard(
                            event: e.event,
                            sharedWith: e.sharedWith,
                            ctx: ctx,
                          ),
                        ),
                      if (allDay.isNotEmpty && timed.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: Divider(height: 1, color: colors.divider),
                        ),
                      for (final e in timed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
                          child: _PersonEventCard(
                            event: e.event,
                            sharedWith: e.sharedWith,
                            ctx: ctx,
                          ),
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
  const _PersonAllDayCard({
    required this.event,
    required this.ctx,
    this.sharedWith = const [],
  });

  final CalendarEvent event;
  final CalendarViewContext ctx;
  final List<String> sharedWith;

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
              if (sharedWith.isNotEmpty) ...[
                _SharedMark(names: sharedWith, color: fg, size: 16),
                const SizedBox(width: YahkSpacing.x2),
              ],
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
  const _PersonEventCard({
    required this.event,
    required this.ctx,
    this.sharedWith = const [],
  });

  final CalendarEvent event;
  final CalendarViewContext ctx;
  final List<String> sharedWith;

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
                      if (sharedWith.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.group_outlined,
                              size: 14,
                              color: colors.textDim,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                _withLabel(sharedWith),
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

/// A shared mark: who else the event belongs to, as a tooltip on an icon.
class _SharedMark extends StatelessWidget {
  const _SharedMark({
    required this.names,
    required this.color,
    required this.size,
  });

  final List<String> names;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: _withLabel(names),
        child: Icon(Icons.group_outlined, size: size, color: color),
      );
}

class _TimelineAllDayBand extends StatelessWidget {
  const _TimelineAllDayBand({
    required this.spans,
    required this.cells,
    required this.colWidth,
    required this.day,
    required this.ctx,
  });

  /// Events drawn once across columns [first]..[last].
  final List<({CalendarEvent event, int first, int last})> spans;

  /// Each column's own all-day events.
  final List<List<_ShownEvent>> cells;
  final double colWidth;
  final DateTime day;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    final columnLines = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(width: CalendarSizes.gutter),
        for (final _ in cells)
          Container(
            width: colWidth,
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: colors.gridLine)),
            ),
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.divider)),
      ),
      padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x1),
      child: Stack(
        children: [
          Positioned.fill(child: columnLines),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final s in spans)
                Padding(
                  padding: EdgeInsets.only(
                    left: CalendarSizes.gutter +
                        s.first * colWidth +
                        CalendarSizes.blockGap,
                    right: (cells.length - 1 - s.last) * colWidth +
                        CalendarSizes.blockGap,
                    bottom: 3,
                  ),
                  child: _TimelineBandBar(event: s.event, ctx: ctx),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: CalendarSizes.gutter,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        top: 6,
                        right: YahkSpacing.x2,
                      ),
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
                  for (final list in cells)
                    SizedBox(
                      width: colWidth,
                      child: _allDayCell(context, list),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _allDayCell(BuildContext context, List<_ShownEvent> list) {
    final colors = CalendarColors.of(context);
    final shown = list.take(_bandMaxRows).toList();
    final overflow = list.length - shown.length;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CalendarSizes.blockGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final e in shown)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: _TimelineBandBar(
                event: e.event,
                sharedWith: e.sharedWith,
                ctx: ctx,
              ),
            ),
          if (overflow > 0)
            GestureDetector(
              onTap: () =>
                  ctx.openDay(context, day, [for (final e in list) e.event]),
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
  const _TimelineBandBar({
    required this.event,
    required this.ctx,
    this.sharedWith = const [],
  });

  final CalendarEvent event;
  final CalendarViewContext ctx;
  final List<String> sharedWith;

  @override
  Widget build(BuildContext context) {
    final fill = ctx.fillOf(event.sourceId);
    final colors = CalendarColors.of(context);
    final fg = event.tentative ? colors.text : colors.onFill;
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
        child: Row(
          children: [
            if (sharedWith.isNotEmpty) ...[
              _SharedMark(names: sharedWith, color: fg, size: 14),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                event.summary,
                maxLines: 1,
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
          ],
        ),
      ),
    );
    if (!ctx.isPast(event)) return bar;
    return Opacity(opacity: CalendarColors.pastOpacity, child: bar);
  }
}

class _PersonTimelineColumn extends StatelessWidget {
  const _PersonTimelineColumn({
    required this.column,
    required this.day,
    required this.blocks,
    required this.colWidth,
    required this.ctx,
  });

  final PeopleColumn column;
  final DateTime day;

  /// The column's own timed events; those drawn across columns are not here.
  final List<_ShownSlot> blocks;
  final double colWidth;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final colors = CalendarColors.of(context);
    const pxPerMinute = CalendarSizes.hourHeight / 60;
    final createOn = column.createSourceId(ctx);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: day == ctx.today ? colors.todayTint.withValues(alpha: 0.06) : null,
        border: Border(left: BorderSide(color: colors.gridLine)),
      ),
      child: Stack(
        children: [
          if (createOn != null)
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
                    sourceId: createOn,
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
          for (final (:slot, :sharedWith) in blocks)
            Positioned(
              top: slot.startMinute * pxPerMinute + 1,
              height: (slot.endMinute - slot.startMinute) * pxPerMinute - 2,
              left:
                  colWidth * slot.column / slot.columns + CalendarSizes.blockGap,
              width: colWidth / slot.columns - 2 * CalendarSizes.blockGap,
              child: _TimelineEventBlock(
                event: slot.event,
                ctx: ctx,
                sharedWith: sharedWith,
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
    this.sharedWith = const [],
  });

  final CalendarEvent event;
  final CalendarViewContext ctx;
  final double height;
  final List<String> sharedWith;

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
              if (sharedWith.isNotEmpty)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: _SharedMark(
                      names: sharedWith,
                      color: text,
                      size: CalendarType.blockTitle,
                    ),
                  ),
                ),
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
