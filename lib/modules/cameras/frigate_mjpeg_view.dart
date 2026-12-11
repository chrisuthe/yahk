import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/frigate_event.dart';
import '../../utils/logger.dart';
import 'frigate_service.dart';

/// Extracts complete JPEG frames (`0xFF 0xD8` .. `0xFF 0xD9`) from a raw
/// multipart/x-mixed-replace MJPEG byte stream, handling chunk boundaries cleanly.
Stream<Uint8List> splitMjpegFrames(Stream<List<int>> chunks) async* {
  const maxBufferBytes = 2 * 1024 * 1024; // 2 MiB safety cap per frame
  final buf = BytesBuilder(copy: false);
  var inFrame = false;
  var prev = -1;

  await for (final chunk in chunks) {
    for (var i = 0; i < chunk.length; i++) {
      final b = chunk[i];
      if (!inFrame) {
        if (prev == 0xFF && b == 0xD8) {
          inFrame = true;
          buf.clear();
          buf.addByte(0xFF);
          buf.addByte(0xD8);
        }
      } else {
        buf.addByte(b);
        if (prev == 0xFF && b == 0xD9) {
          inFrame = false;
          yield buf.takeBytes();
        } else if (buf.length > maxBufferBytes) {
          // Corrupt/unterminated frame — reset and wait for next SOI.
          inFrame = false;
          buf.clear();
        }
      }
      prev = b;
    }
  }
}

/// Live MJPEG viewer for Frigate cameras behind an HTTP/HTTPS reverse proxy
/// where raw go2rtc RTSP (port 8554) is unreachable.
class FrigateMjpegView extends ConsumerStatefulWidget {
  final FrigateCamera camera;
  final BoxFit fit;

  const FrigateMjpegView({
    super.key,
    required this.camera,
    this.fit = BoxFit.contain,
  });

  @override
  ConsumerState<FrigateMjpegView> createState() => _FrigateMjpegViewState();
}

class _FrigateMjpegViewState extends ConsumerState<FrigateMjpegView> {
  final _cancelToken = CancelToken();
  StreamSubscription<Uint8List>? _sub;
  Uint8List? _frame;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final frigate = ref.read(frigateServiceProvider);
      final rawStream = await frigate.openMjpegStream(
        widget.camera,
        cancelToken: _cancelToken,
      );
      if (!mounted) return;
      _sub = splitMjpegFrames(rawStream).listen(
        (frame) {
          if (!mounted) return;
          final prev = _frame;
          setState(() => _frame = frame);
          if (prev != null) {
            unawaited(MemoryImage(prev).evict());
          }
        },
        onError: (Object e) {
          if (!_cancelToken.isCancelled) {
            Log.w('Frigate', 'MJPEG stream error for ${widget.camera.name}: $e');
          }
        },
      );
    } catch (e) {
      if (!_cancelToken.isCancelled) {
        Log.w('Frigate', 'MJPEG open failed for ${widget.camera.name}: $e');
      }
    }
  }

  @override
  void dispose() {
    _cancelToken.cancel('disposed');
    _sub?.cancel();
    final prev = _frame;
    if (prev != null) {
      unawaited(MemoryImage(prev).evict());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    if (frame == null) return const SizedBox.shrink();
    return Image.memory(
      frame,
      fit: widget.fit,
      gaplessPlayback: true,
    );
  }
}
