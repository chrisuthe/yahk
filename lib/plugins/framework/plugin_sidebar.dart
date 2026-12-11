import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../yahk_plugin.dart';
import '../plugin_registry.dart';
import '../../app/theme/yahk_colors.dart';

/// Sidebar widget listing all registered plugins grouped by category.
///
/// The selected plugin is owned by the caller via [selectedId]; sidebar
/// fires [onSelected] when the user taps a row.
class PluginSidebar extends ConsumerWidget {
  /// Currently-selected plugin ID.
  final String selectedId;

  /// Fires when the user selects a different sidebar entry.
  final void Function(String id) onSelected;

  const PluginSidebar({
    super.key,
    required this.selectedId,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    final plugins = ref.watch(visiblePluginsProvider);
    final features = plugins.where((p) => p.category == PluginCategory.feature).toList();
    final devices = plugins.where((p) => p.category == PluginCategory.device).toList();

    // 240 on every canvas the panel ships at; only a portrait panel at a large
    // UI scale is narrow enough for the cap to bite and hand width back to the
    // settings panel.
    final width = math.min(240.0, MediaQuery.sizeOf(context).width * 0.36);

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: c.surface.withValues(alpha: 0.92),
        border: Border(
          right: BorderSide(color: c.inkAt(0.08), width: 1),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(52, 6, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Settings',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: c.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (features.isNotEmpty) ...[
            const _CategoryHeader(label: 'FEATURES'),
            for (final p in features)
              _Row(
                plugin: p,
                selected: p.id == selectedId,
                onTap: () => onSelected(p.id),
              ),
          ],
          if (devices.isNotEmpty) ...[
            const SizedBox(height: 8),
            const _CategoryHeader(label: 'DEVICE'),
            for (final p in devices)
              _Row(
                plugin: p,
                selected: p.id == selectedId,
                onTap: () => onSelected(p.id),
              ),
          ],
        ],
      ),
    );
  }
}

class _CategoryHeader extends StatelessWidget {
  final String label;
  const _CategoryHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 16, 4),
      child: Text(
        label,
        style: TextStyle(
          color: c.textMuted,
          fontSize: 10.5,
          letterSpacing: 1.1,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _Row extends ConsumerWidget {
  final YahkPlugin plugin;
  final bool selected;
  final VoidCallback onTap;

  const _Row({required this.plugin, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
      child: Material(
        color: selected
            ? c.accent.withValues(alpha: 0.16)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: selected
                  ? Border.all(
                      color: c.accent.withValues(alpha: 0.30),
                      width: 1,
                    )
                  : null,
            ),
            child: Row(
              children: [
                Icon(
                  plugin.icon,
                  color: selected ? c.accentText : c.textSecondary,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    plugin.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? c.accentText : c.text,
                      fontSize: 13.5,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (plugin.isCommunity)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      'community',
                      style: TextStyle(color: c.textMuted, fontSize: 9),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
