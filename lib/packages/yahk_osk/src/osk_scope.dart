import 'package:flutter/material.dart';

import 'osk_control.dart';
import 'osk_theme.dart';
import 'osk_widgets.dart';

/// Wraps an app (usually via `MaterialApp.builder`) to mount the on-screen
/// keyboard overlay and override `MediaQuery.viewInsets.bottom` so that
/// dialogs and scrollable contents automatically reserve space for the
/// keyboard without any widget-level changes at call sites.
///
/// Usage:
/// ```dart
/// MaterialApp(
///   builder: (context, child) => YahkOskScope(
///     control: YahkOskControl.install(),
///     theme: const YahkOskTheme(),
///     child: child!,
///   ),
/// )
/// ```
class YahkOskScope extends StatefulWidget {
  final YahkOskControl control;
  final YahkOskTheme theme;
  final Widget child;

  const YahkOskScope({
    super.key,
    required this.control,
    this.theme = const YahkOskTheme(),
    required this.child,
  });

  @override
  State<YahkOskScope> createState() => _YahkOskScopeState();
}

class _YahkOskScopeState extends State<YahkOskScope> {
  @override
  void initState() {
    super.initState();
    widget.control.addListener(_onChange);
  }

  @override
  void dispose() {
    widget.control.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final height = widget.control.visible ? widget.theme.totalHeight : 0.0;
    // Inject the keyboard height as a synthetic bottom viewInset so that
    // any widget that respects viewInsets (Scaffold, AlertDialog, etc.)
    // automatically leaves room for the keyboard.
    final patchedMq = mq.copyWith(
      viewInsets: mq.viewInsets.copyWith(
        bottom: mq.viewInsets.bottom + height,
      ),
    );
    return MediaQuery(
      data: patchedMq,
      child: Stack(
        children: [
          widget.child,
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: YahkOskOverlay(
              control: widget.control,
              theme: widget.theme,
            ),
          ),
        ],
      ),
    );
  }
}
