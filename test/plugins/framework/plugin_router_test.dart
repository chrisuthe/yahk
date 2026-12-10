import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/plugins/framework/plugin_router.dart';

void main() {
  group('PluginRouter', () {
    test('registers GET handler under plugin namespace', () {
      final router = PluginRouter();
      router.register('yahk.test');
      router.get('foo', (req) async {});
      final route = router.resolve('GET', '/api/plugin/yahk.test/foo');
      expect(route, isNotNull);
    });

    test('returns null for unknown route', () {
      final router = PluginRouter();
      final route = router.resolve('GET', '/api/plugin/yahk.test/foo');
      expect(route, isNull);
    });

    test('namespace is scoped per plugin', () {
      final router = PluginRouter();
      router.register('yahk.a');
      router.get('foo', (req) async {});
      router.register('yahk.b');
      router.get('bar', (req) async {});
      expect(router.resolve('GET', '/api/plugin/yahk.a/foo'), isNotNull);
      expect(router.resolve('GET', '/api/plugin/yahk.b/bar'), isNotNull);
      expect(router.resolve('GET', '/api/plugin/yahk.a/bar'), isNull);
    });

    test('matches POST separately from GET on the same path', () {
      final router = PluginRouter();
      router.register('yahk.test');
      router.get('foo', (req) async {});
      expect(router.resolve('GET', '/api/plugin/yahk.test/foo'), isNotNull);
      expect(router.resolve('POST', '/api/plugin/yahk.test/foo'), isNull);
    });

    test('registers PUT and DELETE handlers', () {
      final router = PluginRouter();
      router.register('yahk.test');
      router.put('foo', (req) async {});
      router.delete('foo', (req) async {});
      expect(router.resolve('PUT', '/api/plugin/yahk.test/foo'), isNotNull);
      expect(
          router.resolve('DELETE', '/api/plugin/yahk.test/foo'), isNotNull);
      expect(router.resolve('GET', '/api/plugin/yahk.test/foo'), isNull);
    });

    test(':name segments match one segment and are decoded', () {
      final router = PluginRouter();
      router.register('yahk.test');
      router.put('items/:id', (req) async {});
      final match =
          router.match('PUT', '/api/plugin/yahk.test/items/ha%3Acalendar.x');
      expect(match, isNotNull);
      expect(match!.params, {'id': 'ha:calendar.x'});
      expect(router.match('PUT', '/api/plugin/yahk.test/items'), isNull);
      expect(router.match('PUT', '/api/plugin/yahk.test/items/'), isNull);
      expect(router.match('PUT', '/api/plugin/yahk.test/items/a/b'), isNull);
      expect(router.match('PUT', '/api/plugin/yahk.other/items/a'), isNull);
    });

    test('an exact route wins over a :name route', () {
      final router = PluginRouter();
      router.register('yahk.test');
      Future<void> exact(req) async {}
      router.get('items/:id', (req) async {});
      router.get('items/all', exact);
      final match = router.match('GET', '/api/plugin/yahk.test/items/all');
      expect(match!.handler, same(exact));
      expect(match.params, isEmpty);
    });
  });
}
