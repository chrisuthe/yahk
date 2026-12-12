import 'package:flutter/material.dart';

import '../../app/tokens/calendar_tokens.dart';
import '../../app/tokens/tokens.dart';
import '../../utils/time_format.dart';
import 'calendar_layout.dart';
import 'models.dart';

/// What every view needs to draw, open, create, and delete an event.
class CalendarViewContext {
  const CalendarViewContext({
    required this.sources,
    required this.use24h,
    required this.now,
    this.onCreateEvent,
    this.writableSourceIds = const {},
    this.onEditEvent,
    this.canEditEvent,
    this.onDeleteEvent,
    this.canDeleteEvent,
  });

  final Map<String, CalendarSource> sources;
  final bool use24h;
  final DateTime now;

  /// Called when the user taps an empty time slot or "+ Add" for a day
  /// (optionally targeting a specific [sourceId], e.g. from a person column).
  final void Function(DateTime date, TimeOfDay? time, {String? sourceId})?
      onCreateEvent;

  /// IDs of calendar sources that support creating events (writable HA sources).
  final Set<String> writableSourceIds;

  /// Called when the user taps "Edit event" in the detail sheet.
  final void Function(CalendarEvent event)? onEditEvent;

  /// Whether [event] can be edited (writable HA calendar with `UPDATE_EVENT`).
  final bool Function(CalendarEvent event)? canEditEvent;

  /// Called when the user confirms deleting an event from its detail sheet.
  final Future<bool> Function(CalendarEvent event)? onDeleteEvent;

  /// Whether [event] can be deleted (writable HA calendar with `DELETE_EVENT`).
  final bool Function(CalendarEvent event)? canDeleteEvent;

  bool canCreateOnSource(String sourceId) =>
      onCreateEvent != null && writableSourceIds.contains(sourceId);

  Color colorOf(String sourceId) =>
      Color(sources[sourceId]?.color ?? CalendarSource.defaultColor);

  /// The solid fill an event of [sourceId] is drawn in, under dark text.
  Color fillOf(String sourceId) => CalendarColors.fill(colorOf(sourceId));

  String nameOf(String sourceId) {
    final name = sources[sourceId]?.name ?? '';
    return name.isNotEmpty ? name : sourceId;
  }

  DateTime get today => dateOnly(now);

  /// Ended events draw dimmed.
  bool isPast(CalendarEvent e) => !e.end.isAfter(now);

  bool isNow(CalendarEvent e) =>
      !e.allDay && !e.start.isAfter(now) && e.end.isAfter(now);

  void openEvent(BuildContext context, CalendarEvent event) =>
      showCalendarEventSheet(context, event, this);

  void openDay(
    BuildContext context,
    DateTime day,
    List<CalendarEvent> events,
  ) => showCalendarDaySheet(context, day, events, this);
}

/// The first letter of a source name, for its avatar.
String sourceInitial(String name) =>
    name.isEmpty ? '?' : name.characters.first.toUpperCase();

/// A round initial in a source's fill: the pills' and agenda rows' avatar.
class SourceAvatar extends StatelessWidget {
  const SourceAvatar({
    super.key,
    required this.name,
    required this.fill,
    this.size = CalendarSizes.agendaAvatar,
  });

  final String name;
  final Color fill;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
    child: Text(
      sourceInitial(name),
      style: TextStyle(
        fontSize: CalendarType.control,
        fontWeight: FontWeight.w700,
        color: CalendarColors.of(context).onFill,
      ),
    ),
  );
}

/// One event as an agenda card: times, source avatar, summary, and the
/// source and location under it.
class CalendarEventTile extends StatelessWidget {
  const CalendarEventTile({super.key, required this.event, required this.ctx});

  final CalendarEvent event;
  final CalendarViewContext ctx;

  @override
  Widget build(BuildContext context) {
    final name = ctx.nameOf(event.sourceId);
    final secondary = [
      name,
      if (event.location != null && event.location!.isNotEmpty) event.location!,
    ].join(' · ');
    final now = ctx.isNow(event);
    final (first, second) = inAllDayBand(event)
        ? ('All day', null)
        : (
            formatTime(event.start.toLocal(), ctx.use24h),
            formatTime(event.end.toLocal(), ctx.use24h),
          );
    final card = Padding(
      padding: const EdgeInsets.only(bottom: YahkSpacing.x2),
      child: Material(
        textStyle: CalendarType.of(context),
        color: now ? CalendarColors.of(context).nowTint : CalendarColors.of(context).card,
        borderRadius: BorderRadius.circular(CalendarRadii.card),
        child: InkWell(
          onTap: () => ctx.openEvent(context, event),
          borderRadius: BorderRadius.circular(CalendarRadii.card),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: CalendarSizes.agendaRow,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                YahkSpacing.x2,
                YahkSpacing.x2,
                YahkSpacing.x4,
                YahkSpacing.x2,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: CalendarSizes.agendaTimeWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          first,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: CalendarType.agendaTime,
                            fontWeight: FontWeight.w600,
                            color: CalendarColors.of(context).text,
                          ),
                        ),
                        if (second != null)
                          Text(
                            second,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: YahkFont.body,
                              color: CalendarColors.of(context).textDim,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: YahkSpacing.x4),
                  SourceAvatar(name: name, fill: ctx.fillOf(event.sourceId)),
                  const SizedBox(width: YahkSpacing.x4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          event.summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: CalendarType.agendaTitle,
                            fontWeight: FontWeight.w600,
                            color: CalendarColors.of(context).text,
                            fontStyle: event.tentative
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                        Text(
                          secondary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: CalendarType.agendaMeta,
                            color: CalendarColors.of(context).textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (now) ...[
                    const SizedBox(width: YahkSpacing.x3),
                    const NowTag(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!ctx.isPast(event)) return card;
    return Opacity(opacity: CalendarColors.pastOpacity, child: card);
  }
}

/// "Now" in an accent pill, on the event in progress.
class NowTag extends StatelessWidget {
  const NowTag({super.key, this.fontSize = YahkFont.body});

  final double fontSize;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: YahkSpacing.x3,
      vertical: YahkSpacing.x1,
    ),
    decoration: BoxDecoration(
      color: CalendarColors.of(context).accent,
      borderRadius: BorderRadius.circular(CalendarRadii.card),
    ),
    child: Text(
      'Now',
      style: TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w700,
        color: CalendarColors.of(context).text,
      ),
    ),
  );
}

/// The events of one day as a list, all-day first.
class CalendarDayList extends StatelessWidget {
  const CalendarDayList({
    super.key,
    required this.day,
    required this.events,
    required this.ctx,
    this.shrinkWrap = false,
  });

  final DateTime day;
  final List<CalendarEvent> events;
  final CalendarViewContext ctx;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final list = eventsOnDay(events, day);
    return ListView(
      shrinkWrap: shrinkWrap,
      padding: YahkSpacing.allX3,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            YahkSpacing.x2,
            YahkSpacing.x1,
            YahkSpacing.x2,
            YahkSpacing.x3,
          ),
          child: Text(
            formatDateLong(day),
            style: TextStyle(
              fontSize: YahkFont.titleLg,
              fontWeight: FontWeight.w600,
              color: CalendarColors.of(context).text,
            ),
          ),
        ),
        if (list.isEmpty) const _NoEvents(),
        for (final e in list) CalendarEventTile(event: e, ctx: ctx),
      ],
    );
  }
}

/// Day/agenda's list: [days] days from [start], each with its events.
class CalendarAgenda extends StatelessWidget {
  const CalendarAgenda({
    super.key,
    required this.start,
    required this.events,
    required this.ctx,
    this.days = 7,
  });

  final DateTime start;
  final List<CalendarEvent> events;
  final CalendarViewContext ctx;
  final int days;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        YahkSpacing.x3,
        0,
        YahkSpacing.x4,
        YahkSpacing.x3,
      ),
      children: [for (var i = 0; i < days; i++) ..._day(context, addDays(start, i))],
    );
  }

  List<Widget> _day(BuildContext context, DateTime day) {
    final list = eventsOnDay(events, day);
    final isToday = day == ctx.today;
    final date = formatDateShort(day).toUpperCase();
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(
          YahkSpacing.x2,
          YahkSpacing.x5,
          YahkSpacing.x2,
          YahkSpacing.x3,
        ),
        child: Text(
          isToday ? 'TODAY · $date' : date,
          style: TextStyle(
            fontSize: CalendarType.agendaHeader,
            fontWeight: FontWeight.w700,
            letterSpacing: CalendarType.capsTracking,
            color: isToday
                ? CalendarColors.of(context).accentText
                : CalendarColors.of(context).textMuted,
          ),
        ),
      ),
      if (list.isEmpty) const _NoEvents(),
      for (final e in list) CalendarEventTile(event: e, ctx: ctx),
    ];
  }
}

class _NoEvents extends StatelessWidget {
  const _NoEvents();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      YahkSpacing.x6,
      YahkSpacing.x2,
      YahkSpacing.x2,
      YahkSpacing.x4,
    ),
    child: Text(
      'No events',
      style: TextStyle(
        fontSize: YahkFont.bodyLg,
        color: CalendarColors.of(context).textDim,
      ),
    ),
  );
}

Future<void> _showSheet(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: CalendarColors.of(context).sheet,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxWidth: CalendarSizes.sheetMaxWidth,
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: CalendarColors.of(context).sheetBorder),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(CalendarRadii.sheet),
        ),
      ),
      builder: (context) => DefaultTextStyle.merge(
        style: CalendarType.of(context),
        child: builder(context),
      ),
    );

/// A day's events in a sheet, for "+n" and a tapped month cell.
Future<void> showCalendarDaySheet(
  BuildContext context,
  DateTime day,
  List<CalendarEvent> events,
  CalendarViewContext ctx,
) => _showSheet(
  context,
  (sheet) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: CalendarDayList(
            day: day,
            events: events,
            ctx: ctx,
            shrinkWrap: true,
          ),
        ),
        if (ctx.onCreateEvent != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              YahkSpacing.x6,
              0,
              YahkSpacing.x6,
              YahkSpacing.x4,
            ),
            child: FilledButton.tonalIcon(
              onPressed: () {
                Navigator.of(sheet).pop();
                ctx.onCreateEvent!(day, null);
              },
              icon: const Icon(Icons.add, size: YahkIcon.md),
              label: const Text('Add event'),
              style: FilledButton.styleFrom(
                backgroundColor: CalendarColors.of(sheet).accent.withValues(alpha: 0.18),
                foregroundColor: CalendarColors.of(sheet).accentText,
                shape: const StadiumBorder(),
              ),
            ),
          ),
      ],
    ),
  ),
);

/// Event detail sheet: summary, time, location, description, source, and an
/// optional delete action for writable HA calendars.
Future<void> showCalendarEventSheet(
  BuildContext context,
  CalendarEvent event,
  CalendarViewContext ctx,
) {
  final days = eventDays(event);
  final when = event.allDay || days.first != days.last
      ? eventTimeLabel(event, ctx.use24h)
      : '${formatDateShort(days.first)} · ${eventTimeLabel(event, ctx.use24h)}';

  Widget row(IconData icon, String text, {bool secondary = false}) => Padding(
    padding: const EdgeInsets.only(top: YahkSpacing.x1),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: CalendarSizes.sheetRow),
      child: Row(
        children: [
          Icon(icon, size: YahkIcon.md, color: CalendarColors.of(context).sheetIcon),
          const SizedBox(width: YahkSpacing.x4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: YahkSpacing.x3),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: CalendarType.sheetBody,
                  height: CalendarType.bodyHeight,
                  color: secondary
                      ? CalendarColors.of(context).sheetSecondary
                      : CalendarColors.of(context).text,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  return _showSheet(
    context,
    (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          YahkSpacing.x8,
          0,
          YahkSpacing.x6,
          YahkSpacing.x8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: CalendarSizes.sheetDot,
                  height: CalendarSizes.sheetDot,
                  margin: const EdgeInsets.only(top: YahkSpacing.x3),
                  decoration: BoxDecoration(
                    color: ctx.fillOf(event.sourceId),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: YahkSpacing.x4),
                Expanded(
                  child: Text(
                    event.summary,
                    style: TextStyle(
                      fontSize: CalendarType.sheetTitle,
                      height: CalendarType.titleHeight,
                      fontWeight: FontWeight.w600,
                      color: CalendarColors.of(context).text,
                    ),
                  ),
                ),
                const SizedBox(width: YahkSpacing.x3),
                IconButton(
                  tooltip: 'Close',
                  iconSize: YahkIcon.md,
                  style: IconButton.styleFrom(
                    backgroundColor: CalendarColors.of(context).control,
                    foregroundColor: CalendarColors.of(context).text,
                    fixedSize: const Size.square(CalendarSizes.sheetClose),
                  ),
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(sheet).pop(),
                ),
              ],
            ),
            const SizedBox(height: YahkSpacing.x3),
            row(Icons.schedule, event.tentative ? '$when (tentative)' : when),
            if (event.location != null && event.location!.isNotEmpty)
              row(Icons.place_outlined, event.location!),
            if (event.description != null && event.description!.isNotEmpty)
              row(Icons.notes, event.description!, secondary: true),
            row(
              Icons.calendar_month,
              ctx.nameOf(event.sourceId),
              secondary: true,
            ),
            if (event.uid.isNotEmpty &&
                ((ctx.onEditEvent != null &&
                        (ctx.canEditEvent?.call(event) ?? false)) ||
                    (ctx.onDeleteEvent != null &&
                        (ctx.canDeleteEvent?.call(event) ?? false)))) ...[
              const SizedBox(height: YahkSpacing.x5),
              Row(
                children: [
                  if (ctx.onEditEvent != null &&
                      (ctx.canEditEvent?.call(event) ?? false))
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.of(sheet).pop();
                          ctx.onEditEvent!(event);
                        },
                        icon: const Icon(Icons.edit_outlined, size: YahkIcon.md),
                        label: const Text('Edit event'),
                        style: FilledButton.styleFrom(
                          backgroundColor: CalendarColors.of(sheet)
                              .accent
                              .withValues(alpha: 0.18),
                          foregroundColor: CalendarColors.of(sheet).accentText,
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                  if (ctx.onEditEvent != null &&
                      (ctx.canEditEvent?.call(event) ?? false) &&
                      ctx.onDeleteEvent != null &&
                      (ctx.canDeleteEvent?.call(event) ?? false))
                    const SizedBox(width: YahkSpacing.x3),
                  if (ctx.onDeleteEvent != null &&
                      (ctx.canDeleteEvent?.call(event) ?? false))
                    Expanded(
                      child: _DeleteEventButton(
                        onConfirm: () async {
                          final ok = await ctx.onDeleteEvent!(event);
                          if (ok && sheet.mounted) {
                            Navigator.of(sheet).pop();
                          }
                          return ok;
                        },
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _DeleteEventButton extends StatefulWidget {
  const _DeleteEventButton({required this.onConfirm});

  final Future<bool> Function() onConfirm;

  @override
  State<_DeleteEventButton> createState() => _DeleteEventButtonState();
}

class _DeleteEventButtonState extends State<_DeleteEventButton> {
  bool _armed = false;
  bool _deleting = false;

  Future<void> _tap() async {
    if (_deleting) return;
    if (!_armed) {
      setState(() => _armed = true);
      return;
    }
    setState(() => _deleting = true);
    final ok = await widget.onConfirm();
    if (!ok && mounted) {
      setState(() {
        _deleting = false;
        _armed = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: _deleting ? null : _tap,
        icon: _deleting
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: errorColor,
                ),
              )
            : Icon(
                _armed ? Icons.delete_forever : Icons.delete_outline,
                size: YahkIcon.md,
              ),
        label: Text(
          _deleting
              ? 'Deleting…'
              : _armed
                  ? 'Tap again to delete'
                  : 'Delete event',
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: errorColor,
          backgroundColor: _armed ? errorColor.withValues(alpha: 0.14) : null,
          side: BorderSide(color: errorColor.withValues(alpha: 0.5)),
          shape: const StadiumBorder(),
        ),
      ),
    );
  }
}
