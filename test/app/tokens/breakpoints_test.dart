import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/tokens/breakpoints.dart';

Widget _harness(Size size, void Function(BuildContext) capture) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Builder(builder: (ctx) {
        capture(ctx);
        return const SizedBox.shrink();
      }),
    ),
  );
}

void main() {
  group('YahkBreakpoints', () {
    testWidgets('compact when shortest side < 600', (tester) async {
      late YahkBreakpoint result;
      await tester.pumpWidget(_harness(
        const Size(800, 480),
        (ctx) => result = YahkBreakpoints.of(ctx),
      ));
      expect(result, YahkBreakpoint.compact);
    });

    testWidgets('regular when 600 <= shortest side < 1080', (tester) async {
      late YahkBreakpoint result;
      await tester.pumpWidget(_harness(
        const Size(1184, 864),
        (ctx) => result = YahkBreakpoints.of(ctx),
      ));
      expect(result, YahkBreakpoint.regular);
    });

    testWidgets('wide when shortest side >= 1080', (tester) async {
      late YahkBreakpoint result;
      await tester.pumpWidget(_harness(
        const Size(1920, 1200),
        (ctx) => result = YahkBreakpoints.of(ctx),
      ));
      expect(result, YahkBreakpoint.wide);
    });
  });
}
