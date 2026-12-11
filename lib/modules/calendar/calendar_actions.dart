import 'package:flutter/material.dart' show TimeOfDay;

import '../../models/ha_entity.dart';
import '../../services/home_assistant_service.dart';
import '../../services/voice_assistant_service.dart';
import '../../utils/time_format.dart';
import 'models.dart';

/// Home Assistant `CalendarEntityFeature` bitmask flags.
const int kHaCalendarFeatureCreate = 1;
const int kHaCalendarFeatureDelete = 2;

/// Home Assistant `AssistSatelliteEntityFeature.START_CONVERSATION` bit.
const int kHaAssistFeatureStartConversation = 4;

int? _supportedFeatures(HaEntity? entity) {
  final raw = entity?.attributes['supported_features'];
  return raw is int ? raw : (raw is num ? raw.toInt() : null);
}

/// Whether [source] is an enabled HA calendar that advertises `CREATE_EVENT`.
bool canCreateOnSource(CalendarSource source, Map<String, HaEntity> entities) {
  if (!source.enabled ||
      source.kind != CalendarSourceKind.ha ||
      source.entityId.isEmpty) {
    return false;
  }
  final entity = entities[source.entityId];
  if (entity == null ||
      entity.state == 'unavailable' ||
      entity.state == 'unknown') {
    return false;
  }
  final features = _supportedFeatures(entity);
  return features != null && (features & kHaCalendarFeatureCreate) != 0;
}

/// Whether [source] is an enabled HA calendar that advertises `DELETE_EVENT`.
bool canDeleteOnSource(CalendarSource source, Map<String, HaEntity> entities) {
  if (!source.enabled ||
      source.kind != CalendarSourceKind.ha ||
      source.entityId.isEmpty) {
    return false;
  }
  final entity = entities[source.entityId];
  if (entity == null ||
      entity.state == 'unavailable' ||
      entity.state == 'unknown') {
    return false;
  }
  final features = _supportedFeatures(entity);
  return features != null && (features & kHaCalendarFeatureDelete) != 0;
}

/// Enabled HA calendar sources that support creating events.
List<CalendarSource> writableCalendarSources(
  List<CalendarSource> sources,
  Map<String, HaEntity> entities,
) =>
    [for (final s in sources) if (canCreateOnSource(s, entities)) s];

/// Returns the active `assist_satellite.*` entity ID when it is available and
/// supports `assist_satellite.start_conversation`, or null otherwise.
String? activeVoiceSatelliteId(
  VoiceAssistantService voice,
  Map<String, HaEntity> entities,
) {
  final id = voice.satelliteEntityId;
  if (id == null || id.isEmpty) return null;
  final entity = entities[id];
  if (entity == null ||
      entity.state == 'unavailable' ||
      entity.state == 'unknown') {
    return null;
  }
  final features = _supportedFeatures(entity);
  if (features != null && (features & kHaAssistFeatureStartConversation) == 0) {
    return null;
  }
  return id;
}

String _pad2(int n) => n.toString().padLeft(2, '0');

/// Formats a local date as `YYYY-MM-DD` for HA `calendar.create_event`.
String formatHaDate(DateTime d) =>
    '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';

/// Formats a local date+time as `YYYY-MM-DD HH:MM:SS` for HA `calendar.create_event`.
String formatHaDateTime(DateTime d) =>
    '${formatHaDate(d)} ${_pad2(d.hour)}:${_pad2(d.minute)}:${_pad2(d.second)}';

/// Creates an event on a writable Home Assistant `calendar.*` entity via
/// `calendar.create_event`.
Future<HaReply> createHaCalendarEvent({
  required HomeAssistantService ha,
  required String entityId,
  required String summary,
  required DateTime start,
  required DateTime end,
  required bool allDay,
  String? location,
  String? description,
}) {
  final trimmedSummary = summary.trim();
  if (trimmedSummary.isEmpty) {
    return Future.value(
      const HaReply.error('invalid_input', 'Event title cannot be empty'),
    );
  }

  final serviceData = <String, dynamic>{'summary': trimmedSummary};
  if (allDay) {
    final startDay = DateTime(start.year, start.month, start.day);
    var endDay = DateTime(end.year, end.month, end.day);
    // HA `end_date` is exclusive: a single-day event on Dec 12 ends Dec 13.
    if (!endDay.isAfter(startDay)) {
      endDay = DateTime(startDay.year, startDay.month, startDay.day + 1);
    }
    serviceData['start_date'] = formatHaDate(startDay);
    serviceData['end_date'] = formatHaDate(endDay);
  } else {
    final effectiveEnd = end.isAfter(start)
        ? end
        : start.add(const Duration(hours: 1));
    serviceData['start_date_time'] = formatHaDateTime(start);
    serviceData['end_date_time'] = formatHaDateTime(effectiveEnd);
  }

  final trimmedLoc = location?.trim();
  if (trimmedLoc != null && trimmedLoc.isNotEmpty) {
    serviceData['location'] = trimmedLoc;
  }
  final trimmedDesc = description?.trim();
  if (trimmedDesc != null && trimmedDesc.isNotEmpty) {
    serviceData['description'] = trimmedDesc;
  }

  return ha.request({
    'type': 'call_service',
    'domain': 'calendar',
    'service': 'create_event',
    'target': {'entity_id': entityId},
    'service_data': serviceData,
  });
}

/// Deletes an event from a writable Home Assistant `calendar.*` entity via
/// the `calendar/event/delete` WebSocket command.
Future<HaReply> deleteHaCalendarEvent({
  required HomeAssistantService ha,
  required String entityId,
  required String uid,
  String? recurrenceId,
}) {
  if (uid.isEmpty) {
    return Future.value(
      const HaReply.error('invalid_input', 'Event has no UID to delete'),
    );
  }
  return ha.request({
    'type': 'calendar/event/delete',
    'entity_id': entityId,
    'uid': uid,
    if (recurrenceId != null && recurrenceId.isNotEmpty)
      'recurrence_id': recurrenceId,
  });
}

/// Starts a voice conversation on the kiosk's Assist satellite tailored to
/// creating a calendar event, passing the writable calendar names and any
/// tapped date/time context in `extra_system_prompt`.
Future<HaReply> startVoiceCalendarAdd({
  required HomeAssistantService ha,
  required String satelliteEntityId,
  required List<CalendarSource> writableSources,
  DateTime? prefillDate,
  TimeOfDay? prefillTime,
  CalendarSource? preferredSource,
  bool use24h = false,
}) {
  final String startMessage;
  if (prefillDate != null && prefillTime != null) {
    final dt = DateTime(
      prefillDate.year,
      prefillDate.month,
      prefillDate.day,
      prefillTime.hour,
      prefillTime.minute,
    );
    startMessage =
        'What event should I add for ${formatDateShort(prefillDate)} at '
        '${formatTime(dt, use24h)}?';
  } else if (prefillDate != null) {
    startMessage =
        'What event should I add for ${formatDateShort(prefillDate)}?';
  } else {
    startMessage = 'What event should I add to your calendar?';
  }

  final buf = StringBuffer(
    'The user tapped "Add Event by Voice" on the wall calendar kiosk and wants '
    'to add a calendar event. ',
  );
  if (writableSources.isNotEmpty) {
    final names = writableSources
        .map((s) => '${s.name} (${s.entityId})')
        .join(', ');
    buf.write('Writable calendars: $names. ');
  }
  if (preferredSource != null) {
    buf.write(
      'Default calendar if the user does not specify one: '
      '${preferredSource.name} (${preferredSource.entityId}). ',
    );
  }
  if (prefillDate != null) {
    buf.write('Selected date: ${formatHaDate(prefillDate)}. ');
  }
  if (prefillTime != null) {
    buf.write(
      'Selected start time: ${_pad2(prefillTime.hour)}:${_pad2(prefillTime.minute)}. ',
    );
  }
  buf.write(
    'Use the calendar.create_event tool once you have the title and timing, '
    'and confirm concisely.',
  );

  return ha.request({
    'type': 'call_service',
    'domain': 'assist_satellite',
    'service': 'start_conversation',
    'target': {'entity_id': satelliteEntityId},
    'service_data': {
      'start_message': startMessage,
      'extra_system_prompt': buf.toString(),
      'preannounce': false,
    },
  });
}
