import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/hub_config.dart';
import 'package:yahk/models/immich_album.dart';
import 'package:yahk/models/immich_person.dart';
import 'package:yahk/plugins/immich/immich_plugin.dart';
import 'package:yahk/services/display_mode_service.dart';
import 'package:yahk/services/immich_service.dart';
import 'package:yahk/services/local_api_server.dart';

/// Fake Immich client reached through the provider bridge. Returns canned
/// album/people lists, or throws to exercise the per-list error path.
class _FakeImmichService extends ImmichService {
  _FakeImmichService({
    this.albums,
    this.people,
    this.previewResult = const ImmichPreviewResult(),
    this.assetThumbBytes,
    this.personThumbBytes,
  }) : super(baseUrl: '', apiKey: '');

  final List<ImmichAlbum>? albums;
  final List<ImmichPerson>? people;
  final ImmichPreviewResult previewResult;
  final Map<String, Uint8List>? assetThumbBytes;
  final Map<String, Uint8List>? personThumbBytes;
  PhotoSourcesConfig? lastPreviewConfig;

  @override
  Future<List<ImmichAlbum>> listAlbums() async {
    final a = albums;
    if (a == null) throw Exception('immich unreachable');
    return a;
  }

  @override
  Future<List<ImmichPerson>> listNamedPeople() async {
    final p = people;
    if (p == null) throw Exception('immich unreachable');
    return p;
  }

  @override
  Future<ImmichPreviewResult> fetchPreview(
    PhotoSourcesConfig config, {
    int limit = 12,
    Map<String, String> albumNames = const {},
    Map<String, String> personNames = const {},
  }) async {
    lastPreviewConfig = config;
    return previewResult;
  }

  @override
  Future<({Uint8List bytes, String contentType})?> fetchAssetThumbnail(
    String assetId,
  ) async {
    final bytes = assetThumbBytes?[assetId];
    if (bytes == null) return null;
    return (bytes: bytes, contentType: 'image/jpeg');
  }

  @override
  Future<({Uint8List bytes, String contentType})?> fetchPersonThumbnail(
    String personId,
  ) async {
    final bytes = personThumbBytes?[personId];
    if (bytes == null) return null;
    return (bytes: bytes, contentType: 'image/png');
  }
}

void main() {
  group('Immich photo-sources plugin routes', () {
    late ProviderContainer container;
    late DisplayModeService displayService;
    late HubConfigNotifier configNotifier;
    late LocalApiServer server;
    late int port;
    const testApiKey = 'test-api-key-12345';
    const authHeaders = {'Authorization': 'Bearer $testApiKey'};

    Future<HttpClientResponse> get(String path) async {
      final client = HttpClient();
      final request = await client.get('localhost', port, path);
      authHeaders.forEach((k, v) => request.headers.add(k, v));
      return request.close();
    }

    Future<HttpClientResponse> post(String path, {required String body}) async {
      final client = HttpClient();
      final request = await client.post('localhost', port, path);
      request.headers.contentType = ContentType.json;
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      authHeaders.forEach((k, v) => request.headers.add(k, v));
      request.add(bytes);
      return request.close();
    }

    Future<Map<String, dynamic>> readJson(HttpClientResponse r) async {
      final text = await r.transform(utf8.decoder).join();
      return jsonDecode(text) as Map<String, dynamic>;
    }

    Future<void> startWith(_FakeImmichService fake) async {
      container = ProviderContainer(overrides: [
        immichServiceProvider.overrideWith((ref) => fake),
      ]);
      displayService = DisplayModeService();
      configNotifier = _MemoryHubConfigNotifier();
      configNotifier.state = const HubConfig(apiKey: testApiKey);
      server = LocalApiServer(
        displayModeService: displayService,
        configNotifier: configNotifier,
        readProvider: container.read,
        plugins: [ImmichPlugin()],
      );
      port = await server.start(port: 0);
    }

    tearDown(() async {
      await server.stop();
      displayService.dispose();
      container.dispose();
    });

    test('GET returns live albums/people with thumbnail metadata and selection',
        () async {
      await startWith(_FakeImmichService(
        albums: const [
          ImmichAlbum(
            id: 'a1',
            name: 'Vacation',
            assetCount: 42,
            thumbnailAssetId: 'thumb-1',
          ),
        ],
        people: const [
          ImmichPerson(
            id: 'p1',
            name: 'Arlo',
            numberOfAssets: 17,
            thumbnailPath: '/thumbs/p1.jpg',
          ),
        ],
      ));
      configNotifier.state = configNotifier.state.copyWith(
        photoSources:
            const PhotoSourcesConfig(albumEnabled: true, albumIds: ['a1']),
      );

      final r = await get('/api/plugin/yahk.immich/photo-sources');
      expect(r.statusCode, 200);
      final json = await readJson(r);

      expect(json['albumsError'], isNull);
      expect((json['albums'] as List).single, {
        'id': 'a1',
        'name': 'Vacation',
        'assetCount': 42,
        'thumbnailAssetId': 'thumb-1',
      });
      expect(json['peopleError'], isNull);
      expect((json['people'] as List).single, {
        'id': 'p1',
        'name': 'Arlo',
        'numberOfAssets': 17,
        'hasThumbnail': true,
      });
      final selected = json['selected'] as Map<String, dynamic>;
      expect(selected['albumEnabled'], true);
      expect(selected['albumId'], 'a1');
      expect(selected['albumIds'], ['a1']);
    });

    test('GET reports per-list errors but still returns the selection',
        () async {
      // Both lists throw (Immich unreachable); selection must still come back.
      await startWith(_FakeImmichService());

      final r = await get('/api/plugin/yahk.immich/photo-sources');
      expect(r.statusCode, 200);
      final json = await readJson(r);

      expect(json['albumsError'], isNotNull);
      expect(json['albums'], isEmpty);
      expect(json['peopleError'], isNotNull);
      expect(json['people'], isEmpty);
      expect((json['selected'] as Map)['memoriesEnabled'], true);
    });

    test('POST persists the chosen photo sources via updateConfig', () async {
      await startWith(_FakeImmichService(albums: const [], people: const []));

      final r = await post('/api/plugin/yahk.immich/photo-sources',
          body: jsonEncode({
            'memoriesEnabled': false,
            'albumEnabled': true,
            'albumId': 'album-x',
            'peopleEnabled': true,
            'personIds': ['p1', 'p2'],
            'smartSearchEnabled': true,
            'smartSearchQuery': 'sunset',
          }));
      expect(r.statusCode, 200);
      expect((await readJson(r))['status'], 'saved');

      final saved = configNotifier.state.photoSources;
      expect(saved.memoriesEnabled, false);
      expect(saved.albumEnabled, true);
      expect(saved.albumId, 'album-x');
      expect(saved.peopleEnabled, true);
      expect(saved.personIds, ['p1', 'p2']);
      expect(saved.smartSearchEnabled, true);
      expect(saved.smartSearchQuery, 'sunset');
    });

    test('portal saves face preference with only Memories enabled', () async {
      await startWith(_FakeImmichService(albums: const [], people: const []));
      const path = '/api/plugin/yahk.immich/photo-sources';
      final selected = (await readJson(await get(path)))['selected'] as Map;
      expect(selected['memoriesPreferFaces'], isFalse);
      selected['memoriesPreferFaces'] = true;
      expect((await post(path, body: jsonEncode(selected))).statusCode, 200);
      final reloaded = (await readJson(await get(path)))['selected'] as Map;
      expect(reloaded['memoriesPreferFaces'], isTrue);
    });

    test('POST persists per-source weights from the portal', () async {
      await startWith(_FakeImmichService(albums: const [], people: const []));

      final r = await post('/api/plugin/yahk.immich/photo-sources',
          body: jsonEncode({
            'memoriesEnabled': true,
            'albumEnabled': true,
            'albumId': 'album-x',
            'memoriesWeight': 4,
            'albumWeight': 2,
          }));
      expect(r.statusCode, 200);

      final saved = configNotifier.state.photoSources;
      expect(saved.memoriesWeight, 4);
      expect(saved.albumWeight, 2);
      // Omitted weights fall back to the default rather than zeroing out.
      expect(saved.peopleWeight, 1);
      expect(saved.smartSearchWeight, 1);
    });

    test('GET exposes weights so the portal can render the sliders', () async {
      await startWith(_FakeImmichService(albums: const [], people: const []));

      final r = await get('/api/plugin/yahk.immich/photo-sources');
      final selected = (await readJson(r))['selected'] as Map;
      expect(selected['memoriesWeight'], 1);
      expect(selected['albumWeight'], 1);
      expect(selected['peopleWeight'], 1);
      expect(selected['smartSearchWeight'], 1);
    });

    test('POST preview returns sampled items for submitted config', () async {
      final fake = _FakeImmichService(
        albums: const [],
        people: const [],
        previewResult: const ImmichPreviewResult(
          items: [
            ImmichPreviewItem(
              assetId: 'asset-1',
              sourceKind: ImmichSourceKind.memories,
              sourceLabel: 'On This Day · 3 yrs ago',
            ),
            ImmichPreviewItem(
              assetId: 'asset-2',
              sourceKind: ImmichSourceKind.album,
              sourceLabel: 'Family Favorites',
            ),
          ],
          totalCount: 42,
        ),
      );
      await startWith(fake);

      final r = await post('/api/plugin/yahk.immich/preview',
          body: jsonEncode({
            'memoriesEnabled': true,
            'albumEnabled': true,
            'albumIds': ['a1', 'a2'],
          }));
      expect(r.statusCode, 200);
      final json = await readJson(r);
      expect(json['totalCount'], 42);
      expect((json['items'] as List).length, 2);
      expect(fake.lastPreviewConfig?.albumIds, ['a1', 'a2']);
    });

    test('GET asset-thumb and person-thumb proxy image bytes with cache headers',
        () async {
      final fake = _FakeImmichService(
        albums: const [],
        people: const [],
        assetThumbBytes: {'asset-1': Uint8List.fromList([0xFF, 0xD8, 0xFF])},
        personThumbBytes: {'person-1': Uint8List.fromList([0x89, 0x50, 0x4E])},
      );
      await startWith(fake);

      final assetRes = await get('/api/plugin/yahk.immich/asset-thumb/asset-1');
      expect(assetRes.statusCode, 200);
      expect(assetRes.headers.contentType?.mimeType, 'image/jpeg');
      expect(assetRes.headers.value(HttpHeaders.cacheControlHeader),
          contains('max-age=3600'));
      final assetBytes = await assetRes.expand((b) => b).toList();
      expect(assetBytes, [0xFF, 0xD8, 0xFF]);

      final personRes =
          await get('/api/plugin/yahk.immich/person-thumb/person-1');
      expect(personRes.statusCode, 200);
      expect(personRes.headers.contentType?.mimeType, 'image/png');
      final personBytes = await personRes.expand((b) => b).toList();
      expect(personBytes, [0x89, 0x50, 0x4E]);

      final missingRes =
          await get('/api/plugin/yahk.immich/asset-thumb/missing');
      expect(missingRes.statusCode, 404);
    });
  });
}

/// [HubConfigNotifier] that skips disk persistence so tests can call [update]
/// without the Flutter binding or path_provider.
class _MemoryHubConfigNotifier extends HubConfigNotifier {
  @override
  Future<void> update(HubConfig Function(HubConfig) updater) async {
    state = updater(state);
  }
}
