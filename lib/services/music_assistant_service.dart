import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../utils/jwt_payload.dart';
import '../utils/logger.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/hub_config.dart';
import '../models/music_state.dart';
import 'sendspin/sendspin_service.dart';

/// Direct WebSocket client for the Music Assistant API.
///
/// Connects to `ws://host:8095/ws`, authenticates with a token, fetches
/// initial player/queue state, and subscribes to real-time events.
///
/// Replaces the old HA-piggyback approach: this talks directly to MA so we
/// get richer queue data (shuffle, repeat, queue size, next track) that the
/// HA media_player entity doesn't expose.
///
/// On disconnect, automatically reconnects with exponential backoff.
class MusicAssistantService {
  WebSocketChannel? _channel;
  final _stateController = StreamController<MusicPlayerState>.broadcast();
  final _zonesController = StreamController<List<MusicZone>>.broadcast();
  final _connectionController = StreamController<bool>.broadcast();
  final _queueItemsUpdatedController = StreamController<String>.broadcast();
  final Map<String, MusicPlayerState> _playerStates = {};

  /// Ids MA has reported a queue for. Their track position is the queue's:
  /// a player's own `elapsed_time` counts from the start of its stream, and
  /// a stream that runs on across tracks never resets it.
  final Set<String> _queueIds = {};

  /// Synchronous callbacks keyed by message_id. Using callbacks (not
  /// Completers) ensures they run inline when the stream delivers a message,
  /// which matters for tests that drive the fake channel synchronously.
  final Map<String, void Function(dynamic result)> _pendingCommands = {};
  final Map<String, void Function(Object error)> _pendingErrors = {};

  StreamSubscription? _streamSub;
  int _messageCounter = 0;

  /// message_id of the current `auth` command, so its failure is logged as
  /// an auth failure rather than a generic command failure.
  String? _authMsgId;
  bool _isConnected = false;

  // Reconnection state
  String? _url;
  String? _token;
  Timer? _reconnectTimer;
  int _reconnectDelay = 1;
  bool _disposed = false;
  static const int _maxReconnectDelay = 30;
  static const Duration _connectTimeout = Duration(seconds: 10);

  MusicAssistantService();

  /// Test constructor — accepts a pre-built channel (e.g., FakeWebSocketChannel).
  MusicAssistantService.withChannel(WebSocketChannel channel)
      : _channel = channel {
    _listenToChannel();
  }

  /// Opens a WebSocket to the given MA URL and begins authentication.
  /// Accepts http(s):// URLs and converts to ws(s):// automatically.
  Future<void> connectToUrl(String url, String token) async {
    _url = url;
    _token = token;
    _streamSub?.cancel();
    _streamSub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    try {
      _channel = WebSocketChannel.connect(Uri.parse(toWsUrl(url)));
      await _channel!.ready.timeout(_connectTimeout);
    } catch (e) {
      // A timed-out connect can still complete later; close it so it isn't
      // left open with no listener.
      unawaited(_channel?.sink.close().catchError((_) {}));
      _setConnected(false);
      _scheduleReconnect();
      rethrow;
    }
    _reconnectDelay = 1;
    _listenToChannel();
    connect(token);
  }

  // --- Public API ---

  Stream<MusicPlayerState> get playerStateStream => _stateController.stream;
  Stream<List<MusicZone>> get zonesStream => _zonesController.stream;
  Stream<bool> get connectionStateStream => _connectionController.stream;
  Stream<String> get queueItemsUpdatedStream =>
      _queueItemsUpdatedController.stream;
  Map<String, MusicPlayerState> get playerStates =>
      Map.unmodifiable(_playerStates);
  bool get isConnected => _isConnected;

  void _setConnected(bool value) {
    if (_isConnected == value) return;
    _isConnected = value;
    if (!value && _playerStates.isNotEmpty) {
      final last = _playerStates.values.first;
      _playerStates.clear();
      _queueIds.clear();
      _stateController.add(last.copyWith(available: false));
      _emitZones();
    }
    if (!_connectionController.isClosed) {
      _connectionController.add(value);
    }
  }

  void _failPending(Object error) {
    final errors = List<void Function(Object)>.from(_pendingErrors.values);
    _pendingCommands.clear();
    _pendingErrors.clear();
    for (final onErr in errors) {
      onErr(error);
    }
  }

  /// Authenticate with [token] and fetch initial state.
  /// Call this after construction.
  void connect(String token) {
    _token = token;
    Log.i('MA',
        'Connecting with token ${describeJwt(token, const ['is_long_lived', 'token_name', 'iat', 'exp'])}');
    final msgId = _nextMsgId();
    _authMsgId = msgId;
    _pendingCommands[msgId] = (result) {
      Log.i('MA', 'Authenticated');
      _setConnected(true);
      _fetchInitialState();
    };
    // Logged in _onMessage, which has the error code. No retry: the socket
    // stays open and unauthenticated, as before.
    _pendingErrors[msgId] = (_) {};
    _send({'message_id': msgId, 'command': 'auth', 'args': {'token': token}});
  }

  // --- Playback controls ---

  void playPause(String playerId) => sendCommand('player_queues/play_pause', {
    'queue_id': queueIdFor(playerId),
  });

  void nextTrack(String playerId) =>
      sendCommand('player_queues/next', {'queue_id': queueIdFor(playerId)});

  void previousTrack(String playerId) =>
      sendCommand('player_queues/previous', {'queue_id': queueIdFor(playerId)});

  /// Seek to an absolute position (in seconds) within the current track.
  void seek(String playerId, int positionSeconds) {
    final pos = positionSeconds < 0 ? 0 : positionSeconds;
    sendCommand('player_queues/seek', {
      'queue_id': queueIdFor(playerId),
      'position': pos,
    });
  }

  /// Remove a single item from a player queue by queue item ID.
  void removeQueueItem(String playerId, String queueItemId) {
    sendCommand('player_queues/delete_item', {
      'queue_id': queueIdFor(playerId),
      'item_id_or_index': queueItemId,
    });
  }

  /// Clear all upcoming items from a player queue.
  void clearQueue(String playerId) {
    sendCommand('player_queues/clear', {'queue_id': queueIdFor(playerId)});
  }

  /// Mark a media item as favorite by its canonical MA URI.
  void addFavorite(String uri) {
    sendCommand('music/favorites/add_item', {'item': uri});
  }

  /// Remove a media item from favorites by media type and library item ID.
  void removeFavorite(String mediaType, String itemId) {
    sendCommand('music/favorites/remove_item', {
      'media_type': mediaType,
      'library_item_id': itemId,
    });
  }

  void setVolume(String playerId, double volume) {
    final level = (volume * 100).round();
    Log.i('MA', 'setVolume: player=$playerId level=$level');
    sendCommand('players/cmd/volume_set',
        {'player_id': playerId, 'volume_level': level});
  }

  void setShuffle(String playerId, bool shuffle) => sendCommand(
    'player_queues/shuffle',
    {'queue_id': queueIdFor(playerId), 'shuffle_enabled': shuffle},
  );

  void setRepeat(String playerId, String mode) => sendCommand(
    'player_queues/repeat',
    {'queue_id': queueIdFor(playerId), 'repeat_mode': mode},
  );

  // --- Queue & Library ---

  Future<List<MaQueueItem>> getQueueItems(
    String playerId, {
    int limit = 100,
    int offset = 0,
  }) {
    return _sendWithResult(
      'player_queues/items',
      {'queue_id': queueIdFor(playerId), 'limit': limit, 'offset': offset},
      (result) {
        if (result is! List) return <MaQueueItem>[];
        return result
            .map((e) => MaQueueItem.fromMaJson(
                  e as Map<String, dynamic>,
                  imageBaseUrl: _url,
                ))
            .toList();
      },
    );
  }

  Future<List<MaMediaItem>> getLibraryItems(String mediaType,
      {int limit = 100, int offset = 0, bool favorite = false}) {
    return _sendWithResult(
      'music/$mediaType/library_items',
      {
        'limit': limit,
        'offset': offset,
        if (favorite) 'favorite': true,
        'order_by': 'name',
      },
      (result) {
        if (result is! List) return <MaMediaItem>[];
        return result
            .map((e) => MaMediaItem.fromMaJson(
                  e as Map<String, dynamic>,
                  imageBaseUrl: _url,
                ))
            .toList();
      },
    );
  }

  Future<List<MaMediaItem>> getRecentlyPlayed({int limit = 15}) {
    return _sendWithResult(
      'music/recently_played_items',
      {'limit': limit},
      (result) {
        if (result is! List) return <MaMediaItem>[];
        return result
            .whereType<Map<String, dynamic>>()
            .map((e) => MaMediaItem.fromMaJson(e, imageBaseUrl: _url))
            .toList();
      },
    );
  }

  Future<List<MaMediaItem>> getArtistAlbums(String itemId, String provider) {
    return _sendWithResult(
      'music/artists/artist_albums',
      {'item_id': itemId, 'provider_instance_id_or_domain': provider},
      (result) {
        if (result is! List) return <MaMediaItem>[];
        return result
            .whereType<Map<String, dynamic>>()
            .map((e) => MaMediaItem.fromMaJson(e, imageBaseUrl: _url))
            .toList();
      },
    );
  }

  Future<List<MaMediaItem>> getAlbumTracks(String itemId, String provider) {
    return _sendWithResult(
      'music/albums/album_tracks',
      {'item_id': itemId, 'provider_instance_id_or_domain': provider},
      (result) {
        if (result is! List) return <MaMediaItem>[];
        return result
            .whereType<Map<String, dynamic>>()
            .map((e) => MaMediaItem.fromMaJson(e, imageBaseUrl: _url))
            .toList();
      },
    );
  }

  Future<List<MaMediaItem>> getPlaylistTracks(String itemId, String provider) {
    return _sendWithResult(
      'music/playlists/playlist_tracks',
      {'item_id': itemId, 'provider_instance_id_or_domain': provider},
      (result) {
        if (result is! List) return <MaMediaItem>[];
        return result
            .whereType<Map<String, dynamic>>()
            .map((e) => MaMediaItem.fromMaJson(e, imageBaseUrl: _url))
            .toList();
      },
    );
  }

  Future<MaSearchResults> searchLibrary(String query, {int limit = 25}) {
    return _sendWithResult(
      'music/search',
      {
        'search_query': query,
        'media_types': ['track', 'artist', 'album', 'playlist', 'radio'],
        'limit': limit,
      },
      (result) {
        if (result is! Map<String, dynamic>) return const MaSearchResults();
        return MaSearchResults.fromMaJson(result, imageBaseUrl: _url);
      },
    );
  }

  void playMedia(String playerId, MaMediaItem item,
      {String option = 'play'}) {
    final queueId = queueIdFor(playerId);
    sendCommand('player_queues/play_media', {
      'queue_id': queueId,
      'media': item.uri ?? 'library://${item.mediaType}/${item.itemId}',
      'option': option,
    });
  }

  void playQueueItem(String playerId, String queueItemId) {
    final queueId = queueIdFor(playerId);
    sendCommand('player_queues/play_index', {
      'queue_id': queueId,
      'index': queueItemId,
    });
  }

  // ---------------------------------------------------------------------------
  // Multi-room (Players popover) commands
  // ---------------------------------------------------------------------------

  /// Add and/or remove members on a sync-leader player.
  ///
  /// MA's `players/cmd/set_members` (`controllers/players/controller.py:1131`)
  /// is the canonical join/unjoin command. Either list may be empty.
  void setMembers(
    String targetPlayerId, {
    List<String> add = const [],
    List<String> remove = const [],
  }) {
    sendCommand('players/cmd/set_members', {
      'target_player': targetPlayerId,
      'player_ids_to_add': add,
      'player_ids_to_remove': remove,
    });
  }

  /// Set the group volume on a sync-leader player. Maps to MA's
  /// `players/cmd/group_volume` (`controllers/players/controller.py:730`).
  /// [level] is 0.0–1.0; we send 0–100.
  void setGroupVolume(String playerId, double level) {
    sendCommand('players/cmd/group_volume', {
      'player_id': playerId,
      'volume_level': (level * 100).round(),
    });
  }

  /// Toggle mute on a single player. Maps to
  /// `players/cmd/volume_mute` (`controllers/players/controller.py:819`).
  void setMute(String playerId, bool muted) {
    sendCommand('players/cmd/volume_mute', {
      'player_id': playerId,
      'muted': muted,
    });
  }

  /// Toggle group mute. Mutes/unmutes every member.
  /// `players/cmd/group_volume_mute` (`controllers/players/controller.py:800`).
  void setGroupMute(String playerId, bool muted) {
    sendCommand('players/cmd/group_volume_mute', {
      'player_id': playerId,
      'muted': muted,
    });
  }

  /// Stop one player. `players/cmd/stop` (`...:488`).
  void stopPlayer(String playerId) {
    sendCommand('players/cmd/stop', {'player_id': playerId});
  }

  /// Pause one player. `players/cmd/pause` (`...:526`).
  void pausePlayer(String playerId) {
    sendCommand('players/cmd/pause', {'player_id': playerId});
  }

  /// Pause every player that is currently playing. MA exposes no
  /// single "pause-all" endpoint — we iterate and send individual
  /// pause commands.
  void pauseAll() {
    for (final entry in playerStates.entries) {
      if (entry.value.available && entry.value.isPlaying) {
        pausePlayer(entry.key);
      }
    }
  }

  /// Move the playing queue from [sourceQueueId] to [targetQueueId].
  /// Maps to MA's `player_queues/transfer`
  /// (`controllers/player_queues.py:990`). The server resumes
  /// playback on the target if the source was playing.
  void transferQueue(String sourceQueueId, String targetQueueId) {
    sendCommand('player_queues/transfer', {
      'source_queue_id': sourceQueueId,
      'target_queue_id': targetQueueId,
    });
  }

  /// Resolve the correct queue ID for a player. The player state's
  /// activeZoneId (from queue_updated events) is the canonical queue ID.
  /// Falls back to the player ID itself if no queue state is available.
  String queueIdFor(String playerId) {
    final source = playerStates[playerId]?.activeZoneId;
    return source == null || source.isEmpty ? playerId : source;
  }

  /// Generic command sender. Responses are handled internally.
  void sendCommand(String command, Map<String, dynamic> args) {
    final msgId = _nextMsgId();
    // No response handler needed for fire-and-forget commands; register a
    // no-op so stale message_ids don't linger.
    _pendingCommands[msgId] = (_) {};
    _send({'message_id': msgId, 'command': command, 'args': args});
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _streamSub?.cancel();
    _failPending(StateError('MusicAssistantService disposed'));
    _stateController.close();
    _zonesController.close();
    _connectionController.close();
    _queueItemsUpdatedController.close();
    _channel?.sink.close();
  }

  // --- Internal helpers ---

  void _listenToChannel() {
    _streamSub?.cancel();
    _streamSub = _channel!.stream.listen(
      _onMessage,
      onError: (error) {
        Log.e('MA', 'WebSocket error: $error');
        _setConnected(false);
        _failPending(StateError('MA WebSocket error: $error'));
        _scheduleReconnect();
      },
      onDone: () {
        Log.i('MA',
            'WebSocket closed (code ${_channel?.closeCode}, reason ${_channel?.closeReason})');
        _setConnected(false);
        _failPending(StateError('MA WebSocket closed'));
        _scheduleReconnect();
      },
    );
  }

  void _scheduleReconnect() {
    if (_disposed || _url == null || _token == null) return;
    _reconnectTimer?.cancel();
    Log.w('MA', 'Reconnecting in ${_reconnectDelay}s...');
    _reconnectTimer = Timer(Duration(seconds: _reconnectDelay), () async {
      if (_disposed) return;
      try {
        _pendingCommands.clear();
        await connectToUrl(_url!, _token!);
        Log.i('MA', 'Socket reopened');
      } catch (e) {
        Log.e('MA', 'Reconnect failed: $e');
        _reconnectDelay = (_reconnectDelay * 2).clamp(1, _maxReconnectDelay);
        _scheduleReconnect();
      }
    });
  }

  void _fetchInitialState() {
    final playersMsgId = _nextMsgId();
    _pendingCommands[playersMsgId] = (result) {
      if (result is List) {
        for (final item in result) {
          final player = item as Map<String, dynamic>;
          final state = MusicPlayerState.fromMaPlayerEvent(
            player,
            imageBaseUrl: _url,
          );
          // Key by player_id (matching _handleEvent's object_id) so players
          // whose active_source differs from player_id don't split entries.
          final id = player['player_id'] as String?;
          if (id != null && id.isNotEmpty) {
            _playerStates[id] = state;
            _stateController.add(state);
          }
        }
        _emitZones();
      }
    };
    _send({'message_id': playersMsgId, 'command': 'players/all', 'args': {}});

    final queuesMsgId = _nextMsgId();
    _pendingCommands[queuesMsgId] = (result) {
      if (result is List) {
        for (final item in result) {
          final queue = item as Map<String, dynamic>;
          final queueState = MusicPlayerState.fromMaQueueEvent(
            queue,
            imageBaseUrl: _url,
          );
          final id = queueState.activeZoneId;
          if (id != null && id.isNotEmpty) {
            _queueIds.add(id);
            final existing = _playerStates[id];
            final merged = existing == null
                ? queueState.copyWith(available: false)
                : existing.copyWith(
                    playbackState: queueState.playbackState,
                    currentTrack: _mergeTrackMetadata(
                        queueState.currentTrack, existing.currentTrack),
                    position: queueState.position,
                    positionAsOf: queueState.positionAsOf,
                    shuffle: queueState.shuffle,
                    repeatMode: queueState.repeatMode,
                    nextTrack: queueState.nextTrack,
                    queueSize: queueState.queueSize,
                  );
            _playerStates[id] = merged;
            _stateController.add(merged);
          }
        }
        _emitZones();
      }
    };
    _send({
      'message_id': queuesMsgId,
      'command': 'player_queues/all',
      'args': {},
    });
  }

  void _onMessage(dynamic raw) {
    final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw as String) as Map<String, dynamic>;
    } catch (e) {
      Log.e('MA', 'Message parse error: $e');
      return;
    }

    if (msg.containsKey('event')) {
      _handleEvent(msg);
    } else if (msg.containsKey('error_code')) {
      final msgId = msg['message_id'] as String?;
      final details = msg['details'] ?? msg['error_code'];
      if (msgId != null && msgId == _authMsgId) {
        Log.e('MA', 'Auth failed: ${msg['error_code']} ${msg['details'] ?? ''}');
      } else {
        Log.e('MA', 'Command $msgId failed: $details');
      }
      if (msgId != null) {
        _pendingCommands.remove(msgId);
        _pendingErrors.remove(msgId)?.call(StateError('MA error: $details'));
      }
    } else if (msg.containsKey('result')) {
      _handleResponse(msg);
    }
  }

  void _handleResponse(Map<String, dynamic> msg) {
    final msgId = msg['message_id'] as String?;
    if (msgId == null) return;

    _pendingErrors.remove(msgId);
    final handler = _pendingCommands.remove(msgId);
    handler?.call(msg['result']);
  }

  void _handleEvent(Map<String, dynamic> msg) {
    final event = msg['event'] as String?;
    final objectId = msg['object_id'] as String?;
    final rawData = msg['data'];

    if (event == null || objectId == null) return;

    if (event == 'queue_items_updated') {
      if (!_queueItemsUpdatedController.isClosed) {
        _queueItemsUpdatedController.add(objectId);
      }
      return;
    }

    // queue_time_updated fires roughly once per second while a track is
    // playing. MA emits the elapsed seconds as a bare number (not a
    // map), so it slips past the map-shape filter below — we handle
    // it specially to keep the progress bar advancing without needing
    // a client-side ticker.
    if (event == 'queue_time_updated') {
      final elapsed = (rawData as num?)?.toDouble();
      if (elapsed == null) return;
      // queue_time_updated's object_id is the queue id; same id used
      // as activeZoneId on the matching player state. positionAsOf is
      // "now" — the elapsed value is fresh from the server. Smooth
      // ticking between events is the UI's responsibility (see
      // MusicPlayerState.correctedPosition()).
      final existing = _playerStates[objectId];
      if (existing == null) return;
      _queueIds.add(objectId);
      final updated = existing.copyWith(
        position: Duration(milliseconds: (elapsed * 1000).round()),
        positionAsOf: DateTime.now(),
      );
      _playerStates[objectId] = updated;
      _stateController.add(updated);
      return;
    }

    if (event == 'player_removed') {
      final removed = _playerStates.remove(objectId);
      _queueIds.remove(objectId);
      if (removed != null) {
        _stateController.add(removed.copyWith(available: false));
        _emitZones();
      }
      return;
    }
    if (rawData is! Map<String, dynamic>) return;
    final data = rawData;
    MusicPlayerState updated;
    if (event == 'player_updated' || event == 'player_added') {
      // Player events carry volume/name — merge over existing queue state
      final playerState = MusicPlayerState.fromMaPlayerEvent(
        data,
        imageBaseUrl: _url,
      );
      final existing = _playerStates[objectId];
      final hasQueue = _queueIds.contains(objectId);
      updated = existing == null
          ? playerState
          : existing.copyWith(
              playbackState: playerState.playbackState,
              volume: playerState.volume,
              muted: playerState.muted,
              position: hasQueue ? existing.position : playerState.position,
              positionAsOf:
                  hasQueue ? existing.positionAsOf : playerState.positionAsOf,
              activeZoneId: playerState.activeZoneId,
              activeZoneName: playerState.activeZoneName,
              available: playerState.available,
              provider: playerState.provider,
              groupMembers: playerState.groupMembers,
              syncedTo: playerState.syncedTo,
              currentTrack: _mergeTrackMetadata(
                  playerState.currentTrack, existing.currentTrack),
            );
    } else if (event == 'queue_updated') {
      // Queue events carry track/shuffle/repeat — merge over existing player state.
      // Preserve existing track/artwork if the queue event doesn't include one.
      final queueState = MusicPlayerState.fromMaQueueEvent(
        data,
        imageBaseUrl: _url,
      );
      _queueIds.add(objectId);
      final existing = _playerStates[objectId];
      updated = existing == null
          ? queueState.copyWith(available: false)
          : existing.copyWith(
              playbackState: queueState.playbackState,
              currentTrack: _mergeTrackMetadata(
                  queueState.currentTrack, existing.currentTrack),
              position: queueState.position,
              positionAsOf: queueState.positionAsOf,
              shuffle: queueState.shuffle,
              repeatMode: queueState.repeatMode,
              nextTrack: queueState.nextTrack,
              queueSize: queueState.queueSize,
            );
    } else {
      return;
    }

    _playerStates[objectId] = updated;
    _stateController.add(updated);
    _emitZones();
  }

  /// Merge incoming track metadata onto existing for the same track.
  ///
  /// MA emits two event shapes for the same track: `queue_updated` carries
  /// rich metadata (image, provider, audio format, year), while
  /// `player_updated` emits a sparse `current_media` (title/artist/album
  /// only). Without a merge, every player_updated would clobber the rich
  /// fields and the mini-stats row would empty out.
  ///
  /// Identity is `queue_item_id` — the same stable UUID on both event
  /// types' payloads. Title-equality is the legacy fallback for the
  /// HA-attribute path; it's unreliable cross-event because MA formats
  /// display names differently per event type ("Chiquitita" vs
  /// "ABBA - Chiquitita"), so the gate is `queue_item_id`-first.
  ///
  /// On a same-track match, every nullable field is filled from existing
  /// when incoming has none. On a different track, existing is dropped
  /// entirely (incoming wins, including its null values).
  MusicTrack? _mergeTrackMetadata(MusicTrack? incoming, MusicTrack? existing) {
    if (incoming == null) return existing;
    if (existing == null) return incoming;
    final sameTrack = (incoming.queueItemId != null &&
            existing.queueItemId != null)
        ? incoming.queueItemId == existing.queueItemId
        : incoming.title == existing.title;
    if (!sameTrack) return incoming;
    return MusicTrack(
      title: incoming.title,
      artist: incoming.artist,
      album: incoming.album,
      imageUrl: incoming.imageUrl ?? existing.imageUrl,
      duration: incoming.duration,
      queueItemId: incoming.queueItemId ?? existing.queueItemId,
      provider: incoming.provider ?? existing.provider,
      format: incoming.format ?? existing.format,
      year: incoming.year ?? existing.year,
      uri: incoming.uri ?? existing.uri,
      mediaType: incoming.mediaType ?? existing.mediaType,
      itemId: incoming.itemId ?? existing.itemId,
      favorite: incoming.favorite ?? existing.favorite,
    );
  }

  void _emitZones() {
    final zones = _playerStates.entries
        .map((e) => MusicZone(
              id: e.key,
              name: e.value.activeZoneName ?? e.key,
              isActive: e.value.isPlaying,
            ))
        .toList();
    _zonesController.add(zones);
  }

  void _send(Map<String, dynamic> msg) {
    if (_channel == null) {
      Log.w('MA', 'Send dropped (not connected): ${msg['command']}');
      return;
    }
    _channel!.sink.add(jsonEncode(msg));
  }

  static const Duration _commandTimeout = Duration(seconds: 10);

  Future<T> _sendWithResult<T>(
    String command,
    Map<String, dynamic> args,
    T Function(dynamic result) parser,
  ) {
    if (_channel == null) {
      return Future<T>.error(
        StateError('MA command "$command" failed: not connected'),
      );
    }
    final completer = Completer<T>();
    final msgId = _nextMsgId();
    _pendingCommands[msgId] = (result) {
      if (completer.isCompleted) return;
      try {
        completer.complete(parser(result));
      } catch (e) {
        Log.e('MA', 'Parse error for $command: $e');
        completer.completeError(e);
      }
    };
    _pendingErrors[msgId] = (error) {
      if (!completer.isCompleted) completer.completeError(error);
    };
    _send({'message_id': msgId, 'command': command, 'args': args});
    return completer.future.timeout(
      _commandTimeout,
      onTimeout: () {
        _pendingCommands.remove(msgId);
        _pendingErrors.remove(msgId);
        throw TimeoutException(
            'MA command "$command" timed out after ${_commandTimeout.inSeconds}s',
            _commandTimeout);
      },
    );
  }

  String _nextMsgId() => 'msg_${++_messageCounter}';

  @visibleForTesting
  static String toWsUrl(String url) {
    var result = url
        .replaceFirst(RegExp(r'^http://'), 'ws://')
        .replaceFirst(RegExp(r'^https://'), 'wss://');
    if (!result.endsWith('/ws')) {
      result = '${result.trimRight().replaceFirst(RegExp(r'/$'), '')}/ws';
    }
    return result;
  }
}

final musicAssistantServiceProvider = Provider<MusicAssistantService>((ref) {
  final maUrl = ref.watch(hubConfigProvider.select((c) => c.musicAssistantUrl));
  final maToken = ref.watch(hubConfigProvider.select((c) => c.musicAssistantToken));
  final service = MusicAssistantService();
  ref.onDispose(() => service.dispose());
  if (maUrl.isNotEmpty && maToken.isNotEmpty) {
    service.connectToUrl(maUrl, maToken).catchError(
        (e) => Log.e('MA', 'Connection failed: $e'));
  }
  return service;
});

/// Emits the latest player state for any player that changed.
/// Widgets watch this to rebuild on playback updates.
final maPlayerStateProvider = StreamProvider<MusicPlayerState>((ref) {
  final service = ref.watch(musicAssistantServiceProvider);
  return service.playerStateStream;
});

/// Emits the current MA WebSocket connection state and updates live on
/// auth / disconnect / reconnect.
final maConnectedProvider = StreamProvider<bool>((ref) {
  final service = ref.watch(musicAssistantServiceProvider);
  final controller = StreamController<bool>();
  controller.add(service.isConnected);
  final sub = service.connectionStateStream.listen(controller.add);
  ref.onDispose(() {
    sub.cancel();
    controller.close();
  });
  return controller.stream;
});

/// Emits the full map of all player states whenever any player updates.
/// Uses [mapEquals] to skip emissions where nothing actually changed
/// (e.g. duplicate player_updated events with identical data).
final maAllPlayersProvider =
    StreamProvider<Map<String, MusicPlayerState>>((ref) {
  final service = ref.watch(musicAssistantServiceProvider);
  final snapshots = StreamController<Map<String, MusicPlayerState>>();
  snapshots.add(service.playerStates);
  final sub = service.playerStateStream.listen(
    (_) => snapshots.add(service.playerStates),
  );
  ref.onDispose(() {
    sub.cancel();
    snapshots.close();
  });
  return snapshots.stream.distinct(mapEquals);
});

/// User's manual player selection, shared across all music UI surfaces.
/// `null` means "use the default" from [pickDefaultPlayer].
final selectedPlayerProvider = StateProvider<String?>((ref) => null);

/// Keep the preferred room intact while its group or availability changes.
class MusicDestinations {
  final Map<String, MusicPlayerState> rooms;
  final _leaders = <String, String>{};

  MusicDestinations(Map<String, MusicPlayerState> players)
    : rooms = Map.fromEntries(
        players.entries.where((e) => e.key.isNotEmpty && e.value.available),
      ) {
    for (final room in rooms.entries) {
      final leader = room.value.syncedTo;
      if (rooms.containsKey(leader)) {
        _leaders[room.key] = leader!;
      } else if (leader == null) {
        for (final id in room.value.groupMembers) {
          if (id != room.key && rooms.containsKey(id)) {
            _leaders.putIfAbsent(id, () => room.key);
          }
        }
      }
    }
    // Leader and follower events arrive separately during a regroup.
    for (final id in _leaders.keys.toList()) {
      final seen = {id};
      var leader = _leaders[id]!;
      while (_leaders.containsKey(leader) && seen.add(leader)) {
        leader = _leaders[leader]!;
      }
      if (seen.contains(leader)) {
        _leaders.remove(id);
      } else {
        _leaders[id] = leader;
      }
    }
  }

  String leaderOf(String id) => _leaders[id] ?? id;

  late final members = _groupMembers();

  Map<String, List<String>> _groupMembers() {
    final groups = {
      for (final e in destinations) e.key: [e.key],
    };
    for (final id in rooms.keys) {
      final leader = leaderOf(id);
      if (leader != id) groups[leader]!.add(id);
    }
    return groups;
  }

  late final labels = _roomLabels();

  Map<String, String> _roomLabels() {
    final names = rooms.map((id, room) {
      final name = room.activeZoneName?.trim();
      return MapEntry(id, name == null || name.isEmpty ? id : name);
    });
    final seen = <String>{'Automatic'};
    final duplicates = {
      for (final name in names.values)
        if (!seen.add(name)) name,
    };
    return names.map(
      (id, name) =>
          MapEntry(id, duplicates.contains(name) ? '$name ($id)' : name),
    );
  }

  Iterable<MapEntry<String, MusicPlayerState>> get destinations =>
      rooms.entries.where((e) => leaderOf(e.key) == e.key);

  String? select(
    HubConfig config, {
    String? selectedId,
    String? sendspinClientId,
    bool tracksOnly = false,
  }) {
    final eligible = tracksOnly
        ? Map.fromEntries(
            rooms.entries.where((e) => rooms[leaderOf(e.key)]!.hasTrack),
          )
        : rooms;
    final id = eligible.containsKey(selectedId)
        ? selectedId
        : _defaultRoom(eligible, config, sendspinClientId);
    return id == null ? null : leaderOf(id);
  }
}

final musicDestinationsProvider = Provider(
  (ref) => MusicDestinations(
    ref.watch(maAllPlayersProvider).valueOrNull ?? const {},
  ),
);

final _localClientIdProvider = Provider<String?>((ref) {
  final info = ref.watch(sendspinServiceProvider).pairingInfo;
  info.addListener(ref.invalidateSelf);
  ref.onDispose(() => info.removeListener(ref.invalidateSelf));
  return info.value?.clientId;
});

final musicTargetProvider = Provider.family<String?, bool>((ref, tracksOnly) {
  final config = ref.watch(hubConfigProvider);
  return ref
      .watch(musicDestinationsProvider)
      .select(
        config,
        selectedId: ref.watch(selectedPlayerProvider),
        sendspinClientId: config.sendspinEnabled
            ? ref.watch(_localClientIdProvider)
            : null,
        tracksOnly: tracksOnly,
      );
});

String? pickDefaultPlayer(
  Map<String, MusicPlayerState> players,
  HubConfig config, {
  String? sendspinClientId,
}) => MusicDestinations(
  players,
).select(config, sendspinClientId: sendspinClientId);

String? _defaultRoom(
  Map<String, MusicPlayerState> players,
  HubConfig config,
  String? sendspinClientId,
) {
  final configured = config.defaultMusicZone;
  if (players.containsKey(configured)) return configured;

  if (config.sendspinEnabled) {
    if (sendspinClientId != null &&
        sendspinClientId.isNotEmpty &&
        players.containsKey(sendspinClientId)) {
      return sendspinClientId;
    }
    if (config.sendspinPlayerName.isNotEmpty) {
      final name = config.sendspinPlayerName.toLowerCase();
      String? fallbackMatch;
      for (final entry in players.entries) {
        if (entry.value.activeZoneName?.toLowerCase() == name) {
          if (entry.value.isSendspinPlayer) return entry.key;
          fallbackMatch ??= entry.key;
        }
      }
      if (fallbackMatch != null) return fallbackMatch;
    }
  }

  // First player that's actively playing.
  final playing = players.entries
      .where((e) => e.value.isPlaying)
      .map((e) => e.key)
      .firstOrNull;
  if (playing != null) return playing;

  // Fall back to first available.
  return players.keys.firstOrNull;
}
