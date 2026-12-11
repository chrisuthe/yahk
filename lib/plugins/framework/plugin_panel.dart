import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../yahk_plugin.dart';
import '../../app/theme/yahk_colors.dart';

/// Renders a single plugin's settings panel: header (name, icon) plus the
/// plugin's `buildSettingsWidget` output.
///
/// Used by the sidebar layout to show the currently-selected plugin's UI.
class PluginPanel extends ConsumerWidget {
  final YahkPlugin plugin;

  const PluginPanel({super.key, required this.plugin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final compact = MediaQuery.sizeOf(context).width < 640;
    final outerH = compact ? 12.0 : 28.0;
    final cardPad = compact ? 12.0 : 20.0;
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: outerH, vertical: 24),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: c.accent.withValues(alpha: 0.25),
                        width: 1,
                      ),
                    ),
                    child: Icon(plugin.icon, color: c.accentText, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      plugin.name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.text,
                        fontSize: 23,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Material(
                color: c.surface.withValues(alpha: 0.82),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: c.inkAt(0.09), width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: EdgeInsets.all(cardPad),
                  child: plugin.buildSettingsWidget(ref),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
