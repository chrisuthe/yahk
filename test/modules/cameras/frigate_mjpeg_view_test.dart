import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/modules/cameras/frigate_mjpeg_view.dart';

void main() {
  test('splitMjpegFrames extracts frames across multipart and chunk boundaries',
      () async {
    final frame1 = [0xFF, 0xD8, 0x01, 0x02, 0xFF, 0xD9];
    final frame2 = [0xFF, 0xD8, 0xAA, 0xBB, 0xCC, 0xFF, 0xD9];
    final header = '--frame\r\nContent-Type: image/jpeg\r\n\r\n'.codeUnits;
    final raw = <int>[...header, ...frame1, ...header, ...frame2];

    // Feed 3-byte chunks so SOI (FF D8) and EOI (FF D9) are split across chunks.
    final chunks = <List<int>>[];
    for (var i = 0; i < raw.length; i += 3) {
      chunks.add(raw.sublist(i, i + 3 > raw.length ? raw.length : i + 3));
    }

    final frames = await splitMjpegFrames(Stream.fromIterable(chunks)).toList();
    expect(frames, [Uint8List.fromList(frame1), Uint8List.fromList(frame2)]);
  });
}
