import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/services/immich_service.dart';
import 'package:yahk/services/immich_sources.dart';

void main() {
  const prefer = PhotoSourcesConfig(memoriesPreferFaces: true);
  const url = 'https://immich.example';
  const quota = ImmichService.kSourceQuota;
  final first = List.generate(quota, (i) => 'photo$i');
  late List<List<String>> groups;
  late Dio dio;
  late ImmichService service;
  final requests = <String>[];
  final failures = <String>{};
  final matches = <String>{};

  Map<String, dynamic> asset(String id) => {
    'id': id,
    'fileCreatedAt': '2023-01-01T00:00:00Z',
  };

  setUp(() {
    groups = [
      first,
      ['late'],
    ];
    requests.clear();
    failures.clear();
    matches.clear();
    dio = Dio(BaseOptions(baseUrl: url));
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path == '/api/albums/a') {
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                data: {
                  'assets': [asset('album')],
                },
              ),
            );
            return;
          }
          final data = <dynamic>[];
          if (options.path == '/api/memories') {
            for (final (index, ids) in groups.indexed) {
              data.add(<String, dynamic>{
                'data': {'year': DateTime.now().year - index - 1},
                'assets': ids.map(asset).toList(),
              });
            }
          } else {
            expect(options.path, '/api/faces');
            final id = options.queryParameters['id'] as String;
            requests.add(id);
            if (failures.contains(id)) {
              handler.reject(DioException(requestOptions: options));
              return;
            }
            if (matches.contains(id)) {
              data.add({
                'person': id == 'late' ? null : {'name': ''},
                'imageWidth': 100,
                'imageHeight': 100,
                'boundingBoxX1': id == 'late' ? 40 : 10,
                'boundingBoxX2': id == 'late' ? 60 : 30,
                'boundingBoxY1': 40,
                'boundingBoxY2': 60,
              });
            }
          }
          handler.resolve(
            Response<List<dynamic>>(requestOptions: options, data: data),
          );
        },
      ),
    );
    service = ImmichService(baseUrl: url, apiKey: 'key', dio: dio);
  });

  test('off caps memories without looking up faces', () async {
    await service.refresh(const PhotoSourcesConfig());
    expect(service.memories.map((p) => p.assetId), unorderedEquals(first));
    expect(requests, isEmpty);
  });

  test(
    'one centered unassigned face beyond quota excludes earlier years',
    () async {
      matches.add('late');
      await service.refresh(prefer);
      expect(service.memories.single.assetId, 'late');
      expect(service.memories.single.dateLabel, '2 years ago today');
    },
  );

  test(
    'keeps unnamed and unassigned faces despite failures and warms crops',
    () async {
      groups = [
        ['bad', 'none', 'unnamed'],
        ['late', 'none'],
      ];
      failures.add('bad');
      matches.addAll(['unnamed', 'late']);
      await service.refresh(prefer);
      expect(
        service.memories.map((p) => p.assetId),
        unorderedEquals(['unnamed', 'late']),
      );
      expect(await service.resolveFocalPoint('unnamed'), (x: 0.2, y: 0.5));
      expect(await service.resolveFocalPoint('late'), kCenterFocalPoint);
      expect(requests, unorderedEquals(['bad', 'none', 'unnamed', 'late']));
    },
  );

  test(
    'no matches falls back to capped selection after checking every year',
    () async {
      await service.refresh(prefer);
      expect(service.memories.map((p) => p.assetId), unorderedEquals(first));
      expect(requests, hasLength(quota + 1));
    },
  );

  test('all failures fall back independently of the album source', () async {
    groups = [
      ['bad'],
    ];
    failures.add('bad');
    await service.refresh(prefer.copyWith(albumEnabled: true, albumId: 'a'));
    expect(
      service.memories.map((p) => p.assetId),
      unorderedEquals(['bad', 'album']),
    );
    expect(requests, ['bad']);
    failures.clear();
    matches.add('bad');
    await service.refresh(prefer);
    expect(await service.resolveFocalPoint('bad'), (x: 0.2, y: 0.5));
  });

  test('ordered selection stops as soon as quota is satisfied', () async {
    final source = MemoriesSource(
      dio: dio,
      baseUrl: url,
      hasFaces: (id) async {
        requests.add(id);
        return id != first.first;
      },
    );
    final photos = await source.fetch(limit: 2);
    expect(photos.map((p) => p.assetId), first.skip(1).take(2));
    expect(requests, first.take(3));
  });

  test('empty memories do not trigger lookups', () async {
    groups = [];
    await service.refresh(prefer);
    expect(service.memories, isEmpty);
    expect(requests, isEmpty);
  });
}
