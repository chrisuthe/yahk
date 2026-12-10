import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/yahk_theme_id.dart';
import '../../config/hub_config.dart';
import '../../config/screen_background.dart';
import 'yahk_colors.dart';

/// The theme the config selects, following `HubConfig.theme` live.
final yahkThemeIdProvider = Provider<YahkThemeId>((ref) {
  final wire = ref.watch(hubConfigProvider.select((c) => c.theme));
  return YahkThemeId.fromWire(wire);
});

/// The palette the app wears, following `HubConfig.theme` live.
final yahkColorsProvider = Provider<YahkColors>((ref) {
  return YahkColors.forTheme(ref.watch(yahkThemeIdProvider));
});

/// What sits behind the active screens, following `HubConfig.screenBackground`.
final screenBackgroundProvider = Provider<ScreenBackground>((ref) {
  final wire = ref.watch(hubConfigProvider.select((c) => c.screenBackground));
  return ScreenBackground.fromWire(wire);
});
