import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../plugins/yahk_plugin.dart';
import '../../plugins/plugin_registry.dart';
import '../../plugins/framework/plugin_sidebar.dart';
import '../../plugins/framework/plugin_panel.dart';
import '../../app/theme/yahk_colors.dart';
import '../../widgets/themed_background.dart';

/// Persists the active Settings sidebar plugin across PageView index shifts
/// (e.g., when adding/removing a Swipe screen shifts Settings' page index).
final selectedSettingsPluginProvider = StateProvider<String?>((ref) => null);

/// Settings screen — sidebar of registered plugins on the left, the selected
/// plugin's panel on the right. Each plugin owns its own fields and persists
/// changes via [HubConfigNotifier.update]; there's no global save button.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final plugins = ref.watch(visiblePluginsProvider);
    final storedId = ref.watch(selectedSettingsPluginProvider);
    // Fall back to the first visible plugin when nothing is selected yet, or
    // when the previously-selected plugin has since been hidden (e.g. Capture
    // after its enable flag was turned off).
    final fallbackId = plugins.isNotEmpty ? plugins.first.id : '';
    final selectedId =
        (storedId != null && plugins.any((p) => p.id == storedId))
            ? storedId
            : fallbackId;
    // Material rather than a coloured Container: the panels' ListTiles paint
    // their ink on the nearest Material, which a ColoredBox would cover.
    return ThemedBackground.photo(
      strength: TintStrength.medium,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PluginSidebar(
            selectedId: selectedId,
            onSelected: (id) =>
                ref.read(selectedSettingsPluginProvider.notifier).state = id,
          ),
          Expanded(child: _buildSelectedPanel(plugins, selectedId)),
        ],
      ),
    );
  }

  Widget _buildSelectedPanel(List<YahkPlugin> plugins, String selectedId) {
    if (plugins.isEmpty) return const SizedBox.shrink();
    YahkPlugin plugin = plugins.first;
    for (final p in plugins) {
      if (p.id == selectedId) {
        plugin = p;
        break;
      }
    }
    return PluginPanel(plugin: plugin);
  }
}
