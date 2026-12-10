import 'package:flutter_test/flutter_test.dart';
import 'package:yahk/config/yahk_theme_id.dart';

void main() {
  test('fromWire reads known values', () {
    expect(YahkThemeId.fromWire('bright'), YahkThemeId.bright);
    expect(YahkThemeId.fromWire('warm'), YahkThemeId.warm);
  });

  test('unknown and null load as classic', () {
    expect(YahkThemeId.fromWire('nope'), YahkThemeId.classic);
    expect(YahkThemeId.fromWire(null), YahkThemeId.classic);
  });

  test('wire and label', () {
    expect(YahkThemeId.warm.wire, 'warm');
    expect(YahkThemeId.bright.label, 'Bright');
  });

  test('wire round-trips for all 12', () {
    for (final id in YahkThemeId.values) {
      expect(YahkThemeId.fromWire(id.wire), id, reason: id.name);
    }
  });

  test('wire values are the persisted strings', () {
    expect(YahkThemeId.values.map((t) => t.wire).toList(), [
      'classic',
      'bright',
      'warm',
      'memories',
      'catppuccin_latte',
      'catppuccin_frappe',
      'catppuccin_macchiato',
      'catppuccin_mocha',
      'tokyonight_night',
      'tokyonight_storm',
      'tokyonight_moon',
      'tokyonight_day',
    ]);
  });

  test('labels', () {
    expect(YahkThemeId.catppuccinFrappe.label, 'Catppuccin Frappé');
    expect(YahkThemeId.tokyoNight.label, 'Tokyo Night');
  });

  test('old configs load', () {
    expect(YahkThemeId.fromWire('bright'), YahkThemeId.bright);
    expect(YahkThemeId.fromWire('Catppuccin'), YahkThemeId.classic);
  });
}
