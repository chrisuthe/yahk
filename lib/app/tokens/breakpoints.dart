// lib/app/tokens/breakpoints.dart
import 'package:flutter/widgets.dart';

/// Coarse responsive buckets driven by `MediaQuery.shortestSide`. No screen
/// consumes these yet; they're plumbed through so per-screen reflow can be
/// added incrementally without re-architecting.
enum YahkBreakpoint { compact, regular, wide }

class YahkBreakpoints {
  YahkBreakpoints._();

  /// Returns the breakpoint bucket for the current MediaQuery context.
  /// Thresholds are in *post-scale* logical pixels — i.e. after
  /// [YahkScaleScope] has divided the physical size by `uiScale`.
  static YahkBreakpoint of(BuildContext context) {
    final shortSide = MediaQuery.sizeOf(context).shortestSide;
    if (shortSide < 600) return YahkBreakpoint.compact;
    if (shortSide < 1080) return YahkBreakpoint.regular;
    return YahkBreakpoint.wide;
  }
}
