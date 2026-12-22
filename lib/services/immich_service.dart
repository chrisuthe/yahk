import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../utils/logger.dart';
import '../models/immich_album.dart';
import '../models/immich_person.dart';
import '../models/photo_memory.dart';
import 'immich_sources.dart';
import 'immich_weighted_merge.dart';

// dart:io and path_provider are native-only, guarded by kIsWeb at runtime.
import 'dart:io' if (dart.library.html) 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../config/hub_config.dart';

/// A normalized focal point in `[0,1]` image coordinates — the center of the
/// crop window we want to keep visible. `(0.5, 0.5)` is the geometric center
/// (today's default crop). Kept framework-free (a plain record, not a Flutter
/// `Alignment`) so the carousel widget builds the `Alignment` from it.
typedef FocalPoint = ({double x, double y});

/// The geometric-center focal point — the safe fallback whenever a photo has
/// no detected faces or its face fetch fails / hasn't completed.
const FocalPoint kCenterFocalPoint = (x: 0.5, y: 0.5);

typedef _FaceInfo = ({bool detected, FocalPoint focal});

/// Which photo source produced a preview item.
enum ImmichSourceKind {
  memories,
  album,
  people,
  smartSearch,
}

/// A single sampled photo returned by [ImmichService.fetchPreview].
class ImmichPreviewItem {
  final String assetId;
  final ImmichSourceKind sourceKind;
  final String sourceLabel;

  const ImmichPreviewItem({
    required this.assetId,
    required this.sourceKind,
    required this.sourceLabel,
  });

  Map<String, dynamic> toJson() => {
        'assetId': assetId,
        'sourceKind': sourceKind.name,
        'sourceLabel': sourceLabel,
      };
}

/// Result of [ImmichService.fetchPreview]: a weighted sample of preview items
/// plus an estimated total photo count across the active sources.
class ImmichPreviewResult {
  final List<ImmichPreviewItem> items;
  final int totalCount;

  const ImmichPreviewResult({
    this.items = const [],
    this.totalCount = 0,
  });

  Map<String, dynamic> toJson() => {
        'items': items.map((e) => e.toJson()).toList(),
        'totalCount': totalCount,
      };
}

/// Fetches and caches photos from Immich's memories API.
///
/// The ambient display cycles through "on this day" photos, so we load
/// all available memories at startup, shuffle them for variety, and
/// prefetch the next few to disk. This ensures smooth crossfade
/// transitions without visible network loading.
class ImmichService {
  final Dio _dio;
  final String _baseUrl;
  final String _apiKey;
  final List<PhotoMemory> _cachedMemories = [];
  final List<String> _cachedFilePaths = [];
  final Map<String, Future<_FaceInfo>> _faces = {};
  final Set<String> _failedFaces = {};
  int _currentIndex = 0;

  ImmichService({
    required String baseUrl,
    required String apiKey,
    @visibleForTesting Dio? dio,
  })  : _baseUrl = baseUrl,
        _apiKey = apiKey,
        _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl,
              headers: buildAuthHeaders(apiKey),
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
            ));

  List<PhotoMemory> get memories => List.unmodifiable(_cachedMemories);
  int get currentIndex => _currentIndex;
  String get baseUrl => _baseUrl;
  Map<String, String> get authHeaders => buildAuthHeaders(_apiKey);

  /// Thumbnail URL for an Immich asset (`size=thumbnail`).
  String assetThumbnailUrl(String assetId) =>
      '$_baseUrl/api/assets/$assetId/thumbnail?size=thumbnail';

  /// Face-avatar thumbnail URL for an Immich person.
  String personThumbnailUrl(String personId) =>
      '$_baseUrl/api/people/$personId/thumbnail';

  /// Fetches raw bytes + content-type for an asset thumbnail (used by the web
  /// portal proxy route so `immichApiKey` never leaves the device).
  Future<({Uint8List bytes, String contentType})?> fetchAssetThumbnail(
    String assetId,
  ) =>
      _fetchThumbnailBytes(
        '/api/assets/$assetId/thumbnail',
        queryParameters: const {'size': 'thumbnail'},
      );

  /// Fetches raw bytes + content-type for a person face avatar.
  Future<({Uint8List bytes, String contentType})?> fetchPersonThumbnail(
    String personId,
  ) =>
      _fetchThumbnailBytes('/api/people/$personId/thumbnail');

  Future<({Uint8List bytes, String contentType})?> _fetchThumbnailBytes(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    if (_baseUrl.isEmpty || _apiKey.isEmpty) return null;
    try {
      final response = await _dio.get<List<int>>(
        path,
        queryParameters: queryParameters,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      final ct = response.headers.value('content-type') ?? 'image/jpeg';
      return (bytes: Uint8List.fromList(data), contentType: ct);
    } catch (e) {
      Log.w('Immich', 'Thumbnail fetch $path failed: $e');
      return null;
    }
  }

  /// Replaces cached memories for testing without a live Immich server.
  @visibleForTesting
  void setMemoriesForTesting(List<PhotoMemory> photos) {
    _cachedMemories
      ..clear()
      ..addAll(photos);
    _currentIndex = 0;
  }

  /// Immich uses x-api-key header authentication (not Bearer tokens).
  static Map<String, String> buildAuthHeaders(String apiKey) => {
        'x-api-key': apiKey,
      };

  /// Per-source quota for the merged carousel. 50 is enough variety per
  /// source to keep the rotation interesting without letting a 3,000-asset
  /// album drown out a 30-photo memory set.
  static const int kSourceQuota = 50;

  /// (Re)build the photo cache from the currently-enabled sources.
  /// Reads [PhotoSourcesConfig], constructs the enabled sources, fetches
  /// in parallel, and replaces [_cachedMemories] only if the union is
  /// non-empty (so a transient failure doesn't blank the carousel).
  Future<void> refresh(PhotoSourcesConfig config) async {
    // The ambient screen re-runs this on a 5-minute timer regardless of
    // whether Immich is set up, so bail out here rather than let every
    // source fail against an unusable host.
    if (_baseUrl.isEmpty || _apiKey.isEmpty) return;
    final sources = <PhotoSource>[];
    final weights = <int>[];
    if (config.memoriesEnabled) {
      if (config.memoriesPreferFaces) {
        // Retry unavailable lookups on refresh, not during prefetch.
        for (final id in _failedFaces) {
          _faces.remove(id);
        }
        _failedFaces.clear();
      }
      sources.add(MemoriesSource(
        dio: _dio,
        baseUrl: _baseUrl,
        hasFaces: config.memoriesPreferFaces
            ? (id) async => (await _resolveFaces(id)).detected
            : null,
      ));
      weights.add(config.memoriesWeight);
    }
    if (config.albumEnabled && config.albumIds.isNotEmpty) {
      sources.add(AlbumSource(
        dio: _dio,
        baseUrl: _baseUrl,
        albumIds: config.albumIds,
      ));
      weights.add(config.albumWeight);
    }
    if (config.peopleEnabled && config.personIds.isNotEmpty) {
      sources.add(PeopleSource(
        dio: _dio,
        baseUrl: _baseUrl,
        personIds: config.personIds,
      ));
      weights.add(config.peopleWeight);
    }
    if (config.smartSearchEnabled && config.smartSearchQuery.isNotEmpty) {
      sources.add(SmartSearchSource(
        dio: _dio,
        baseUrl: _baseUrl,
        query: config.smartSearchQuery,
      ));
      weights.add(config.smartSearchWeight);
    }
    final merged = await mergeSources(
      sources,
      limitPerSource: kSourceQuota,
      weights: weights,
    );
    if (merged.isEmpty) {
      Log.w('Immich',
          'All sources returned zero photos; keeping prior cache');
      return;
    }
    _cachedMemories
      ..clear()
      ..addAll(merged);
    _currentIndex = 0;
    if (!kIsWeb) _evictOldCache();
  }

  /// Lightweight preview sample for the "What do you want to see?" builder.
  ///
  /// Samples photos from each active source in [config] without mutating
  /// [_cachedMemories] or [_currentIndex], returning up to [limit] weighted
  /// [ImmichPreviewItem]s with human-readable source badges plus an estimated
  /// total photo count.
  Future<ImmichPreviewResult> fetchPreview(
    PhotoSourcesConfig config, {
    int limit = 12,
    Map<String, String> albumNames = const {},
    Map<String, String> personNames = const {},
  }) async {
    if (_baseUrl.isEmpty || _apiKey.isEmpty || config.activeSourceCount == 0) {
      return const ImmichPreviewResult();
    }

    final pools = <Future<({List<ImmichPreviewItem> items, int weight, int count})>>[];

    if (config.memoriesEnabled) {
      pools.add(() async {
        try {
          final photos = await MemoriesSource(
            dio: _dio,
            baseUrl: _baseUrl,
            hasFaces: config.memoriesPreferFaces
                ? (id) async => (await _resolveFaces(id)).detected
                : null,
          ).fetch(limit: kSourceQuota);
          final items = photos.map((p) {
            final label = p.yearsAgo > 0
                ? 'On This Day · ${p.yearsAgo} ${p.yearsAgo == 1 ? 'yr' : 'yrs'} ago'
                : 'On This Day';
            return ImmichPreviewItem(
              assetId: p.assetId,
              sourceKind: ImmichSourceKind.memories,
              sourceLabel: label,
            );
          }).toList()
            ..shuffle();
          return (items: items, weight: config.memoriesWeight, count: items.length);
        } catch (e) {
          Log.w('Immich', 'Preview memories failed: $e');
          return (items: const <ImmichPreviewItem>[], weight: config.memoriesWeight, count: 0);
        }
      }());
    }

    if (config.albumEnabled && config.albumIds.isNotEmpty) {
      pools.add(() async {
        final perAlbum = await Future.wait(config.albumIds.map((id) async {
          try {
            final res = await _dio.get<Map<String, dynamic>>('/api/albums/$id');
            final album = res.data ?? const <String, dynamic>{};
            final name = (album['albumName'] as String?)?.trim();
            final label = (name != null && name.isNotEmpty)
                ? name
                : (albumNames[id] ?? 'Album');
            final assets = (album['assets'] as List<dynamic>?) ?? const [];
            final parsed = parseAssetList(
              assets.cast<Map<String, dynamic>>(),
              _baseUrl,
            );
            return parsed
                .map((p) => ImmichPreviewItem(
                      assetId: p.assetId,
                      sourceKind: ImmichSourceKind.album,
                      sourceLabel: label,
                    ))
                .toList();
          } catch (e) {
            Log.w('Immich', 'Preview album $id failed: $e');
            return const <ImmichPreviewItem>[];
          }
        }));
        final seen = <String>{};
        final union = <ImmichPreviewItem>[];
        for (final list in perAlbum) {
          for (final item in list) {
            if (seen.add(item.assetId)) union.add(item);
          }
        }
        union.shuffle();
        return (items: union, weight: config.albumWeight, count: union.length);
      }());
    }

    if (config.peopleEnabled && config.personIds.isNotEmpty) {
      pools.add(() async {
        final perPerson = await Future.wait(config.personIds.map((personId) async {
          try {
            final res = await _dio.post<Map<String, dynamic>>(
              '/api/search/metadata',
              data: {
                'personIds': [personId],
                'type': 'IMAGE',
                'size': kSourceQuota,
              },
            );
            final result = res.data ?? const <String, dynamic>{};
            final assetsObj = result['assets'] as Map<String, dynamic>?;
            final rawItems =
                (assetsObj?['items'] as List<dynamic>?) ?? const <dynamic>[];
            final label = personNames[personId] ?? 'People';
            final parsed = parseAssetList(
              rawItems.cast<Map<String, dynamic>>(),
              _baseUrl,
            );
            return parsed
                .map((p) => ImmichPreviewItem(
                      assetId: p.assetId,
                      sourceKind: ImmichSourceKind.people,
                      sourceLabel: label,
                    ))
                .toList();
          } catch (e) {
            Log.w('Immich', 'Preview person $personId failed: $e');
            return const <ImmichPreviewItem>[];
          }
        }));
        final seen = <String>{};
        final union = <ImmichPreviewItem>[];
        for (final list in perPerson) {
          for (final item in list) {
            if (seen.add(item.assetId)) union.add(item);
          }
        }
        union.shuffle();
        return (items: union, weight: config.peopleWeight, count: union.length);
      }());
    }

    if (config.smartSearchEnabled && config.smartSearchQuery.isNotEmpty) {
      pools.add(() async {
        try {
          final photos = await SmartSearchSource(
            dio: _dio,
            baseUrl: _baseUrl,
            query: config.smartSearchQuery,
          ).fetch(limit: kSourceQuota);
          final items = photos
              .map((p) => ImmichPreviewItem(
                    assetId: p.assetId,
                    sourceKind: ImmichSourceKind.smartSearch,
                    sourceLabel: config.smartSearchQuery,
                  ))
              .toList()
            ..shuffle();
          return (
            items: items,
            weight: config.smartSearchWeight,
            count: items.length,
          );
        } catch (e) {
          Log.w('Immich', 'Preview smart search failed: $e');
          return (
            items: const <ImmichPreviewItem>[],
            weight: config.smartSearchWeight,
            count: 0,
          );
        }
      }());
    }

    final resolved = await Future.wait(pools);
    final nonEmpty = resolved.where((p) => p.items.isNotEmpty).toList();
    if (nonEmpty.isEmpty) return const ImmichPreviewResult();

    final uniqueIds = <String>{};
    for (final p in nonEmpty) {
      for (final item in p.items) {
        uniqueIds.add(item.assetId);
      }
    }

    final totalWeight =
        nonEmpty.fold<int>(0, (sum, p) => sum + (p.weight > 0 ? p.weight : 1));
    final picked = <ImmichPreviewItem>[];
    final pickedIds = <String>{};

    // Allocate proportional quotas per non-empty pool, guaranteeing at least 1
    // item per active pool when limit permits.
    for (final pool in nonEmpty) {
      final w = pool.weight > 0 ? pool.weight : 1;
      var quota = ((limit * w) / totalWeight).round();
      if (quota < 1) quota = 1;
      var taken = 0;
      for (final item in pool.items) {
        if (taken >= quota) break;
        if (pickedIds.add(item.assetId)) {
          picked.add(item);
          taken++;
        }
      }
    }

    // Top up from remaining items if rounding left room under limit.
    if (picked.length < limit) {
      for (final pool in nonEmpty) {
        for (final item in pool.items) {
          if (picked.length >= limit) break;
          if (pickedIds.add(item.assetId)) {
            picked.add(item);
          }
        }
      }
    }

    picked.shuffle();
    final trimmed = picked.length > limit ? picked.sublist(0, limit) : picked;
    return ImmichPreviewResult(items: trimmed, totalCount: uniqueIds.length);
  }

  /// Evicts cached photos beyond 200 files or 100 MiB (keeping most recent).
  Future<void> _evictOldCache() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final cacheDir = Directory('${dir.path}/photo_cache');
      if (!await cacheDir.exists()) return;
      final files = <File>[];
      await for (final entity in cacheDir.list()) {
        if (entity is File) files.add(entity);
      }
      if (files.isEmpty) return;

      // Stat each file once asynchronously instead of O(N log N) sync stats.
      final entries = await Future.wait(files.map((f) async {
        final stat = await f.stat();
        return (file: f, modified: stat.modified, size: stat.size);
      }));
      entries.sort((a, b) => b.modified.compareTo(a.modified));

      const maxFiles = 200;
      const maxBytes = 100 * 1024 * 1024; // 100 MiB
      var totalBytes = 0;
      for (var i = 0; i < entries.length; i++) {
        final e = entries[i];
        totalBytes += e.size;
        if (i >= maxFiles || totalBytes > maxBytes) {
          try {
            await e.file.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      Log.w('Immich', 'Cache eviction failed: $e');
    }
  }

  /// Parses the memories API response into flat photo list.
  /// Static for testability without needing a live Immich server.
  static List<PhotoMemory> parseMemories({
    required List<Map<String, dynamic>> memoriesJson,
    required String baseUrl,
    required DateTime today,
  }) {
    final photos = <PhotoMemory>[];
    for (final memory in memoriesJson) {
      final year = (memory['data'] as Map<String, dynamic>?)?['year'] as int?;
      final yearsAgo = year != null ? today.year - year : 0;
      final assets = (memory['assets'] as List<dynamic>?) ?? [];
      for (final asset in assets) {
        photos.add(PhotoMemory.fromImmichAsset(
          asset as Map<String, dynamic>,
          immichBaseUrl: baseUrl,
          yearsAgo: yearsAgo,
        ));
      }
    }
    return photos;
  }

  /// Reduces a list of Immich face records (`AssetFaceResponseDto`, as
  /// returned by `GET /api/faces?id={assetId}`) to a normalized focal point.
  ///
  /// Each face's bounding box is normalized by *its own* `imageWidth` /
  /// `imageHeight` (the reference frame Immich detected it against), so the
  /// result is rendition-independent. The focal point is the center of the
  /// union box across every valid face, clamped to `[0,1]`. Degenerate
  /// records — missing/zero dimensions, missing corners, or zero-area boxes —
  /// are skipped; with no valid faces this returns [kCenterFocalPoint].
  ///
  /// Static and Flutter-free for testability without a live Immich server,
  /// mirroring [parseMemories].
  static FocalPoint computeFocalPoint(List<dynamic> facesJson) {
    double? minX, minY, maxX, maxY;
    for (final raw in facesJson) {
      if (raw is! Map<String, dynamic>) continue;
      final w = (raw['imageWidth'] as num?)?.toDouble() ?? 0;
      final h = (raw['imageHeight'] as num?)?.toDouble() ?? 0;
      if (w <= 0 || h <= 0) continue;
      final x1 = (raw['boundingBoxX1'] as num?)?.toDouble();
      final y1 = (raw['boundingBoxY1'] as num?)?.toDouble();
      final x2 = (raw['boundingBoxX2'] as num?)?.toDouble();
      final y2 = (raw['boundingBoxY2'] as num?)?.toDouble();
      if (x1 == null || y1 == null || x2 == null || y2 == null) continue;
      // Normalize and order corners so a swapped box still yields a valid range.
      final nx1 = (x1 < x2 ? x1 : x2) / w;
      final nx2 = (x1 < x2 ? x2 : x1) / w;
      final ny1 = (y1 < y2 ? y1 : y2) / h;
      final ny2 = (y1 < y2 ? y2 : y1) / h;
      if (nx2 - nx1 <= 0 || ny2 - ny1 <= 0) continue; // zero-area
      minX = minX == null || nx1 < minX ? nx1 : minX;
      minY = minY == null || ny1 < minY ? ny1 : minY;
      maxX = maxX == null || nx2 > maxX ? nx2 : maxX;
      maxY = maxY == null || ny2 > maxY ? ny2 : maxY;
    }
    if (minX == null || minY == null || maxX == null || maxY == null) {
      return kCenterFocalPoint;
    }
    return (
      x: ((minX + maxX) / 2).clamp(0.0, 1.0),
      y: ((minY + maxY) / 2).clamp(0.0, 1.0),
    );
  }

  /// Fetches face bounding boxes for [assetId] from Immich's
  /// `GET /api/faces?id={assetId}` and reduces them to a focal point via
  /// [computeFocalPoint]. Any failure returns [kCenterFocalPoint] so a face
  /// fetch never disrupts the carousel.
  Future<FocalPoint> fetchFocalPoint(String assetId) async =>
      (await _fetchFaces(assetId)).focal;

  Future<_FaceInfo> _fetchFaces(String assetId) async {
    try {
      final res = await _dio.get<List<dynamic>>(
        '/api/faces',
        queryParameters: {'id': assetId},
      );
      final faces = res.data ?? const [];
      return (
        detected: faces.any((face) => face is Map),
        focal: computeFocalPoint(faces),
      );
    } catch (e) {
      Log.w('Immich', 'faces fetch for $assetId failed: $e');
      _failedFaces.add(assetId);
      return (detected: false, focal: kCenterFocalPoint);
    }
  }

  // Share in-flight requests as well as completed crops with prefetch.
  Future<_FaceInfo> _resolveFaces(String assetId) =>
      _faces.putIfAbsent(assetId, () => _fetchFaces(assetId));

  Future<FocalPoint> resolveFocalPoint(String assetId) async =>
      (await _resolveFaces(assetId)).focal;

  /// Returns the next photo in rotation, wrapping around when exhausted.
  PhotoMemory? get nextPhoto {
    if (_cachedMemories.isEmpty) return null;
    final photo = _cachedMemories[_currentIndex % _cachedMemories.length];
    _currentIndex++;
    return photo;
  }

  /// Returns the previous photo in rotation, wrapping around to the end.
  PhotoMemory? get previousPhoto {
    if (_cachedMemories.isEmpty) return null;
    // Step back 2 (undo the post-increment from nextPhoto, then one more)
    // and wrap around to the end of the list if needed.
    final len = _cachedMemories.length;
    _currentIndex = ((_currentIndex - 2) % len + len) % len;
    final photo = _cachedMemories[_currentIndex];
    _currentIndex++;
    return photo;
  }

  /// Returns a usable image source for the given photo.
  /// On native: downloads to local disk cache and returns the file path.
  /// On web: returns the Immich thumbnail URL directly (no disk caching).
  Future<String> cachePhoto(PhotoMemory memory) async {
    if (kIsWeb) {
      return '$_baseUrl/api/assets/${memory.assetId}/thumbnail?size=preview';
    }
    final dir = await getApplicationSupportDirectory();
    final cacheDir = Directory('${dir.path}/photo_cache');
    if (!await cacheDir.exists()) await cacheDir.create(recursive: true);

    final filePath = '${cacheDir.path}/${memory.assetId}.jpg';
    final file = File(filePath);
    if (await file.exists()) return filePath;

    final response = await _dio.get(
      '/api/assets/${memory.assetId}/thumbnail',
      queryParameters: {'size': 'preview'},
      options: Options(responseType: ResponseType.bytes),
    );
    await file.writeAsBytes(response.data as List<int>);
    return filePath;
  }

  /// Fetch the full album list for the Settings picker.
  /// Returns albums sorted by `assetCount` descending so users see their
  /// biggest curated albums first. Auto-imports like "Camera" and
  /// "Screenshots" are intentionally not filtered out — sorting handles
  /// discoverability.
  Future<List<ImmichAlbum>> listAlbums() async {
    final response = await _dio.get<List<dynamic>>('/api/albums');
    final raw = (response.data ?? []).cast<Map<String, dynamic>>();
    final albums = raw.map(ImmichAlbum.fromJson).toList();
    albums.sort((a, b) => b.assetCount.compareTo(a.assetCount));
    return albums;
  }

  /// Fetch the named-people list for the Settings picker.
  /// Filters out unnamed face clusters (Immich auto-creates these for every
  /// detected face) and sorts by `numberOfAssets` descending so the most-
  /// photographed people appear first. `withHidden=false` excludes people
  /// the user has explicitly hidden in Immich.
  ///
  /// Immich's `/api/people` response (`PersonResponseDto`) carries **no**
  /// asset count, so each person's count must be fetched separately from
  /// `/api/people/:id/statistics` — otherwise every chip would read "(0)".
  /// The per-person counts are fetched in parallel and merged in before
  /// sorting.
  Future<List<ImmichPerson>> listNamedPeople() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/people',
      queryParameters: {'withHidden': false, 'size': 500},
    );
    final body = response.data ?? const <String, dynamic>{};
    final people = (body['people'] as List<dynamic>?) ?? const [];
    final named = people
        .cast<Map<String, dynamic>>()
        .map(ImmichPerson.fromJson)
        .where((p) => p.name.isNotEmpty)
        .toList();
    // Fetch per-person counts with bounded concurrency (8 workers) instead of
    // firing up to 500 simultaneous requests against Immich.
    final counted = List<ImmichPerson?>.filled(named.length, null);
    var nextIndex = 0;
    const maxConcurrency = 8;
    final workerCount =
        named.length < maxConcurrency ? named.length : maxConcurrency;
    await Future.wait(List.generate(workerCount, (_) async {
      while (nextIndex < named.length) {
        final i = nextIndex++;
        counted[i] = await _withAssetCount(named[i]);
      }
    }));
    final result = counted.whereType<ImmichPerson>().toList()
      ..sort((a, b) => b.numberOfAssets.compareTo(a.numberOfAssets));
    return result;
  }

  /// Enriches [person] with its asset count from `/api/people/:id/statistics`.
  /// A failing lookup is logged and the person kept (with a 0 count) rather
  /// than dropping them from the picker.
  Future<ImmichPerson> _withAssetCount(ImmichPerson person) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/api/people/${person.id}/statistics',
      );
      final assets = (res.data?['assets'] as num?)?.toInt() ?? 0;
      return person.copyWith(numberOfAssets: assets);
    } catch (e) {
      Log.w('Immich', 'person ${person.id} statistics failed: $e');
      return person;
    }
  }

  /// Pre-downloads the next N photos to disk so transitions are instant.
  /// Skipped on web — photos load directly from the Immich server.
  Future<void> prefetchPhotos({int count = 5}) async {
    if (kIsWeb) return;
    _cachedFilePaths.clear();
    for (var i = 0; i < count && i < _cachedMemories.length; i++) {
      final idx = (_currentIndex + i) % _cachedMemories.length;
      final memory = _cachedMemories[idx];
      final path = await cachePhoto(memory);
      _cachedFilePaths.add(path);
      await resolveFocalPoint(memory.assetId);
    }
  }

  /// Looks up a previously cached file path by asset ID.
  /// On web, returns the network URL directly.
  String? getCachedPath(String assetId) {
    if (kIsWeb) {
      return '$_baseUrl/api/assets/$assetId/thumbnail?size=preview';
    }
    final idx = _cachedFilePaths.indexWhere((p) => p.contains(assetId));
    return idx >= 0 ? _cachedFilePaths[idx] : null;
  }

  void dispose() {
    _dio.close();
  }
}

/// Run every source's fetch in parallel, log failures (don't propagate),
/// and allocate the results into a single shuffled pool. Each source is
/// capped at [limitPerSource] (typically 50) when fetching.
///
/// [weights] is positional against [sources] and defaults to all-1s, which
/// gives every source an equal share of the feed. See [allocateWeighted]
/// for how a share is turned into pool slots.
Future<List<PhotoMemory>> mergeSources(
  List<PhotoSource> sources, {
  required int limitPerSource,
  List<int>? weights,
}) async {
  if (sources.isEmpty) return const [];
  final results = await Future.wait(sources.map((s) async {
    try {
      return await s.fetch(limit: limitPerSource);
    } catch (e) {
      Log.w('Immich', 'Source ${s.runtimeType} failed: $e');
      return const <PhotoMemory>[];
    }
  }));
  return allocateWeighted(
    [
      for (var i = 0; i < results.length; i++)
        WeightedPool(
          photos: results[i],
          weight: (weights != null && i < weights.length) ? weights[i] : 1,
        ),
    ],
    totalSlots: limitPerSource * sources.length,
  );
}

final immichServiceProvider = Provider<ImmichService>((ref) {
  final immichUrl = ref.watch(hubConfigProvider.select((c) => c.immichUrl));
  final immichApiKey =
      ref.watch(hubConfigProvider.select((c) => c.immichApiKey));
  final photoSources =
      ref.watch(hubConfigProvider.select((c) => c.photoSources));
  final service = ImmichService(
    baseUrl: immichUrl,
    apiKey: immichApiKey,
  );
  ref.onDispose(() => service.dispose());
  if (immichUrl.isNotEmpty && immichApiKey.isNotEmpty) {
    service.refresh(photoSources).then((_) {
      if (!kIsWeb) service.prefetchPhotos();
    }).catchError((e) {
      Log.e('Immich', 'Refresh failed: $e');
    });
  }
  return service;
});
