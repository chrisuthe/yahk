import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/app/app.dart';
import 'package:yahk/app/theme/yahk_colors.dart';
import 'package:yahk/app/theme/yahk_theme.dart';

void main() {
  test("classic reproduces today's literals", () {
    expect(YahkColors.classic.raised, kDialogBackground);
    expect(YahkColors.classic.accent, const Color(0xFF646CFF));
    expect(YahkColors.classic.textMuted,
        Colors.white.withValues(alpha: 0.66));
    expect(YahkColors.classic.photoTint(TintStrength.light),
        Colors.black.withValues(alpha: 0.75));
    expect(YahkColors.classic.photoTint(TintStrength.medium),
        Colors.black.withValues(alpha: 0.75));
    expect(YahkColors.classic.photoTint(TintStrength.heavy),
        Colors.black.withValues(alpha: 0.85));
  });

  test('inkAt and canvasAt apply alpha', () {
    expect(YahkColors.classic.inkAt(0.5),
        Colors.white.withValues(alpha: 0.5));
    expect(YahkColors.classic.canvasAt(0.5),
        Colors.black.withValues(alpha: 0.5));
  });

  test('buildYahkTheme(classic) matches the shipped theme', () {
    final theme = buildYahkTheme(YahkColors.classic);
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, Colors.black);
    expect(theme.dialogTheme.backgroundColor, const Color(0xFF1E1E1E));
    expect(theme.extension<YahkColors>(), YahkColors.classic);
  });

  testWidgets('of() falls back to classic without the extension',
      (tester) async {
    late YahkColors found;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(builder: (context) {
        found = context.yahkColors;
        return const SizedBox.shrink();
      }),
    ));
    expect(found, YahkColors.classic);
  });

  testWidgets('dialogs resolve the extension', (tester) async {
    Color? raised;
    await tester.pumpWidget(MaterialApp(
      theme: buildYahkTheme(YahkColors.classic),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialogContext) {
              raised = dialogContext.yahkColors.raised;
              return const AlertDialog(content: Text('hi'));
            },
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(raised, const Color(0xFF1E1E1E));
  });

  test('calendar palette rides on YahkColors', () {
    expect(YahkColors.classic.calendar.accent, const Color(0xFF646CFF));
    expect(YahkColors.classic.calendar.textMuted, const Color(0xC7FFFFFF));
  });
}
