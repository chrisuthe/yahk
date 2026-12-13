import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/ha_entity.dart';
import 'package:yahk/services/calendar_import_ai.dart';
import 'package:yahk/services/home_assistant_service.dart';

const _event = {
  'title': 'Fair',
  'allDay': true,
  'start': '2027-04-01',
  'end': '2027-04-01',
  'warning': 'Inferred year',
  'location': 'School',
  'description': '',
};

class _Ha extends HomeAssistantService {
  int features = 3;
  bool connected = true;
  final uploads = <String>[];
  final removed = <String>[];
  final files = <String>{};
  final tasks = <Map<String, dynamic>>[];
  Object events = [_event];
  int? failUpload;
  int? failRemoval;
  bool retryOnce = false;

  @override
  bool get isConnected => connected;

  @override
  Map<String, HaEntity> get entities => {
    'ai_task.test': HaEntity(
      entityId: 'ai_task.test',
      state: 'unknown',
      attributes: {'supported_features': features},
      lastChanged: DateTime(2026),
    ),
  };

  @override
  Future<HaReply> request(Map<String, dynamic> message) async {
    expect(message['type'], 'media_source/local_source/remove');
    final id = message['media_content_id'] as String;
    removed.add(id);
    if (failRemoval == uploads.indexOf(id)) {
      return const HaReply.error('unauthorized', 'sensitive error');
    }
    if (retryOnce && uploads.length > 1 && id == uploads[1]) {
      retryOnce = false;
      return const HaReply.error('timeout', null);
    }
    return files.remove(id)
        ? const HaReply.ok(null)
        : const HaReply.error('not_found', null);
  }

  Future<void> serve(HttpRequest request) async {
    expect(request.method, 'POST');
    expect(request.headers.value('authorization'), 'Bearer fixture');
    final bytes = await request.expand((c) => c).toList();
    final response = request.response;
    response.headers.contentType = ContentType.json;
    if (request.uri.path == '/ha/api/media_source/local_source/upload') {
      final body = latin1.decode(bytes);
      const folder = 'media-source://media_source/local/yahk_tmp';
      expect(request.headers.contentType!.mimeType, 'multipart/form-data');
      expect(body, contains('name="media_content_id"\r\n\r\n$folder\r\n'));
      expect(body, contains('Content-Type: image/jpeg\r\n\r\n\xff\xd8'));
      final name = RegExp(
        r'name="file"; filename="([\w-]+\.jpg)"',
      ).firstMatch(body)!.group(1)!;
      if (uploads.isEmpty) {
        expect(body, isNot(contains('private page')));
      } else {
        expect(files, isNot(contains(uploads.first)));
        expect(body, contains('private page'));
      }
      final id = '$folder/$name';
      uploads.add(id);
      files.add(id);
      response.write(
        jsonEncode({
          'media_content_id': uploads.length == failUpload ? 'other-file' : id,
        }),
      );
    } else {
      expect(request.uri.path, '/ha/api/services/ai_task/generate_data');
      expect(request.uri.queryParameters, contains('return_response'));
      tasks.add(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
      response.write(
        jsonEncode({
          'changed_states': [],
          'service_response': {
            'conversation_id': 'fixture',
            'data': {'events': events},
          },
        }),
      );
    }
    await response.close();
  }
}

void main() {
  late _Ha ha;
  late HttpServer server;
  setUp(() async {
    ha = _Ha();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(ha.serve);
  });
  tearDown(() async {
    await server.close(force: true);
    ha.dispose();
  });

  Future<List<Map<String, dynamic>>> extract({
    int pages = 0,
    bool Function()? cancelled,
  }) => extractCalendarEvents(
    ha: ha,
    cancelled: cancelled,
    config: HubConfig(
      haUrl: pages == 0
          ? 'http://127.0.0.1:${server.port}/ha/'
          : 'ws://127.0.0.1:${server.port}/ha/api/websocket',
      haToken: 'fixture',
    ),
    text: pages == 0 ? 'April fair 🎉' : '',
    pages: List.generate(
      pages,
      (i) =>
          Uint8List.fromList(latin1.encode('\xff\xd8private page $i\xff\xd9')),
    ),
  );
  final fails = throwsA(isA<CalendarImportAiException>());

  test(
    'requires online data generation and attachment support before staging',
    () async {
      ha.connected = false;
      expect(calendarAiAvailable(ha), isFalse);
      ha.connected = true;
      ha.features = 2;
      expect(calendarAiAvailable(ha), isFalse);
      ha.features = 1;
      expect(calendarAiAvailable(ha), isTrue);
      await expectLater(extract(pages: 1), fails);
      expect(ha.uploads, isEmpty);
      expect(ha.tasks, isEmpty);
    },
  );

  test(
    'text uses default provider and structured response without staging',
    () async {
      ha.features = 1;
      ha.events = [
        _event,
        {
          ..._event,
          'allDay': false,
          'start': '2027-04-02T10:10',
          'end': '2027-04-02T11:10',
        },
      ];
      expect(await extract(), ha.events);
      final task = ha.tasks.single;
      expect(task['instructions'], contains('April fair 🎉'));
      expect(
        task['structure']['events']['selector']['object']['multiple'],
        true,
      );
      expect(task, isNot(contains('entity_id')));
      expect(task, isNot(contains('attachments')));
      expect(ha.uploads, isEmpty);
    },
  );

  test('rejects entire malformed, empty, or excessive event lists', () async {
    for (final invalid in [
      [],
      List.filled(21, _event),
      [
        _event,
        {..._event, 'start': '2027-02-29'},
      ],
      [
        {..._event, 'allDay': 'true'},
      ],
      [
        {..._event, 'title': ' '},
      ],
      [
        {
          ..._event,
          'allDay': false,
          'start': '2027-04-01T10:00',
          'end': '2027-04-01T10:00',
        },
      ],
    ]) {
      ha.events = invalid;
      await expectLater(extract(), fails);
    }
  });

  test(
    'stages only after probe deletion; removes all pages after extraction',
    () async {
      expect(await extract(pages: 2), [_event]);
      expect(ha.uploads.toSet(), hasLength(3));
      expect(ha.tasks.single['attachments'], [
        for (final id in ha.uploads.skip(1))
          {'media_content_id': id, 'media_content_type': 'image/jpeg'},
      ]);
      expect(ha.removed, ha.uploads);
      expect(ha.files, isEmpty);
    },
  );

  test('failed probe removal prevents staging documents', () async {
    ha.failRemoval = 0;
    await expectLater(extract(pages: 1), fails);
    expect(ha.uploads, hasLength(1));
    expect(ha.tasks, isEmpty);
  });

  for (final pages in [1, 2]) {
    test(
      'cancel after first of $pages pages: cleanup, no more uploads or AI',
      () async {
        await expectLater(
          extract(pages: pages, cancelled: () => ha.uploads.length == 2),
          fails,
        );
        expect(ha.uploads, hasLength(2));
        expect(ha.files, isEmpty);
        expect(ha.tasks, isEmpty);
      },
    );
  }

  test(
    'mismatched upload response cleans only our paths, including failed page',
    () async {
      ha.failUpload = 3;
      await expectLater(extract(pages: 2), fails);
      expect(ha.tasks, isEmpty);
      expect(ha.removed, ha.uploads);
      expect(ha.files, isEmpty);
    },
  );

  test(
    'malformed AI response still cleans up, retrying transient errors',
    () async {
      ha.events = 'sensitive data';
      ha.retryOnce = true;
      await expectLater(extract(pages: 2), fails);
      expect(ha.removed, [...ha.uploads, ha.uploads[1]]);
      expect(ha.files, isEmpty);
    },
  );

  test(
    'permanent cleanup error is surfaced without skipping other files',
    () async {
      ha.failRemoval = 1;
      await expectLater(
        extract(pages: 2),
        throwsA(
          isA<CalendarImportAiException>().having(
            (e) => e.message,
            'message',
            contains('Cleanup failed'),
          ),
        ),
      );
      expect(ha.files, {ha.uploads[1]});
    },
  );
}
