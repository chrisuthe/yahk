import 'package:flutter/material.dart';

import '../app/theme/yahk_colors.dart';

/// Mascot empty-state illustration variants bundled under `branding/empty/`.
enum YahkEmptyMascotKind {
  photos('branding/empty/yahk-empty-photos.webp', Icons.photo_library_outlined),
  cameras('branding/empty/yahk-empty-cameras.webp', Icons.videocam_off),
  homeAssistant('branding/empty/yahk-empty-ha.webp', Icons.cloud_off),
  music('branding/empty/yahk-empty-music.webp', Icons.music_off),
  recipes('branding/empty/yahk-empty-recipes.webp', Icons.restaurant_menu),
  calendar('branding/empty/yahk-empty-calendar.webp', Icons.calendar_month_outlined),
  lists('branding/empty/yahk-empty-lists.webp', Icons.checklist),
  liveTv('branding/empty/yahk-empty-tv.webp', Icons.live_tv);

  final String assetPath;
  final IconData fallbackIcon;

  const YahkEmptyMascotKind(this.assetPath, this.fallbackIcon);
}

/// Muted greyscale illustration of the YAHK mascot for empty / unavailable /
/// unconfigured screen states (e.g., Photos unavailable, No cameras, Home
/// Assistant not connected).
///
/// Falls back gracefully to [YahkEmptyMascotKind.fallbackIcon] if the asset
/// cannot be decoded (e.g., in minimal widget tests without a full bundle).
class YahkEmptyMascot extends StatelessWidget {
  final YahkEmptyMascotKind kind;
  final double size;
  final double opacity;

  const YahkEmptyMascot(
    this.kind, {
    super.key,
    this.size = 148,
    this.opacity = 0.82,
  });

  @override
  Widget build(BuildContext context) {
    final fallbackColor = context.yahkColors.inkAt(0.24);
    final cachePx = (size * MediaQuery.devicePixelRatioOf(context)).round().clamp(64, 512);
    return Opacity(
      opacity: opacity,
      child: Image.asset(
        kind.assetPath,
        width: size,
        height: size,
        cacheWidth: cachePx,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => Icon(
          kind.fallbackIcon,
          size: size * 0.45,
          color: fallbackColor,
        ),
      ),
    );
  }
}
