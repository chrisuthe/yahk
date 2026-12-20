import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/utils/logger.dart';

void main() {
  group('redactSecrets', () {
    test('redacts X-Plex-Token without touching the rest of the URL', () {
      final out = redactSecrets(
          'http://h:32400/video/:/transcode/universal/start.m3u8'
          '?path=%2Flibrary%2Fmetadata%2F28213&X-Plex-Token=EXcyy1vKSaE4prX2'
          '&X-Plex-Product=YAHK');
      expect(out, isNot(contains('EXcyy1vKSaE4prX2')));
      expect(out, contains('X-Plex-Token=REDACTED'));
      // Everything else must survive — the URL is the diagnostic.
      expect(out, contains('path=%2Flibrary%2Fmetadata%2F28213'));
      expect(out, contains('X-Plex-Product=YAHK'));
    });

    test('redacts a token in any position, including last', () {
      expect(redactSecrets('http://h/a?b=1&token=abc123'),
          'http://h/a?b=1&token=REDACTED');
      expect(redactSecrets('http://h/a?X-Plex-Token=abc123'),
          'http://h/a?X-Plex-Token=REDACTED');
    });

    test('leaves URLs without credentials unchanged', () {
      const clean = 'http://h:32400/library/parts/29913/1553708798/file.mkv';
      expect(redactSecrets(clean), clean);
    });
  });

  group('Log buffer', () {
    final savedLevel = Log.level;
    setUp(Log.clearBuffer);
    tearDown(() => Log.level = savedLevel);

    test('keeps lines in order', () {
      Log.i('T', 'one');
      Log.w('T', 'two');
      final lines = Log.recent();
      expect(lines, hasLength(2));
      expect(lines[0], endsWith('[I/T] one'));
      expect(lines[1], endsWith('[W/T] two'));
    });

    test('is bounded, dropping the oldest', () {
      final saved = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {};
      addTearDown(() => debugPrint = saved);
      for (var i = 0; i < Log.bufferCapacity + 5; i++) {
        Log.e('T', 'line $i');
      }
      final lines = Log.recent();
      expect(lines, hasLength(Log.bufferCapacity));
      expect(lines.first, endsWith('line 5'));
      expect(lines.last, endsWith('line ${Log.bufferCapacity + 4}'));
    });

    test('records lines below the print level', () {
      Log.level = LogLevel.error;
      Log.d('T', 'quiet');
      expect(Log.recent().single, endsWith('[D/T] quiet'));
    });

    test('recent(n) returns the last n lines', () {
      for (var i = 0; i < 5; i++) {
        Log.i('T', 'l$i');
      }
      expect(Log.recent(2).map((l) => l.split(' ').last), ['l3', 'l4']);
    });
  });
}
