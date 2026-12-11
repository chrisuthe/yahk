import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../app/tokens/tokens.dart';
import '../../config/hub_config.dart';
import '../../models/ha_entity.dart';
import '../../services/home_assistant_service.dart';
import 'light_card.dart';
import 'climate_card.dart';
import '../../app/theme/yahk_colors.dart';
import '../../widgets/themed_background.dart';
import '../../widgets/yahk_empty_mascot.dart';

class ControlsScreen extends ConsumerWidget {
  const ControlsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pinned = ref.watch(hubConfigProvider.select((c) => c.pinnedEntityIds));
    final ha = ref.watch(homeAssistantServiceProvider);
    final connected =
        ref.watch(haConnectedProvider).valueOrNull ?? ha.isConnected;

    if (!connected) {
      final haConfigured =
          ref.watch(hubConfigProvider.select((c) => c.haUrl.isNotEmpty));
      return _EmptyState(
        mascot: YahkEmptyMascotKind.homeAssistant,
        title: haConfigured ? 'Reconnecting...' : 'Not connected',
        subtitle: haConfigured
            ? 'Will reconnect automatically'
            : 'Connect Home Assistant in settings',
      );
    }

    if (pinned.isEmpty) {
      return const _EmptyState(
        mascot: YahkEmptyMascotKind.homeAssistant,
        title: 'No devices pinned',
        subtitle: 'Add devices in Settings \u2192 Pinned Devices',
      );
    }

    // Group pinned IDs by domain so each card subscribes only to its own
    // entity via haEntityProvider(id) instead of rebuilding on every HA tick.
    String domainOf(String id) {
      final dot = id.indexOf('.');
      return dot > 0 ? id.substring(0, dot) : '';
    }

    final lightIds = pinned.where((id) => domainOf(id) == 'light').toList();
    final climateIds = pinned.where((id) => domainOf(id) == 'climate').toList();
    final switchIds = pinned.where((id) => domainOf(id) == 'switch').toList();
    final otherIds = pinned
        .where((id) {
          final d = domainOf(id);
          return d != 'light' && d != 'climate' && d != 'switch';
        })
        .toList();

    return ThemedBackground.photo(
      strength: TintStrength.medium,
      child: ListView(
        // Top padding clears the always-visible mic mute icon at top:24,
        // size 33 + IconButton chrome (≈y0–70). 80 gives a small buffer.
        padding: const EdgeInsets.fromLTRB(
            YahkSpacing.x6, YahkSpacing.x20, YahkSpacing.x6, YahkSpacing.x6),
        children: [
          if (lightIds.isNotEmpty) ...[
            const _SectionHeader(title: 'Lights'),
            const SizedBox(height: YahkSpacing.x2),
            ...lightIds.map((id) => _PinnedControlCard(
                  key: ValueKey(id),
                  entityId: id,
                  kind: _ControlKind.light,
                )),
            const SizedBox(height: YahkSpacing.x4),
          ],
          if (climateIds.isNotEmpty) ...[
            const _SectionHeader(title: 'Climate'),
            const SizedBox(height: YahkSpacing.x2),
            ...climateIds.map((id) => _PinnedControlCard(
                  key: ValueKey(id),
                  entityId: id,
                  kind: _ControlKind.climate,
                )),
            const SizedBox(height: YahkSpacing.x4),
          ],
          if (switchIds.isNotEmpty) ...[
            const _SectionHeader(title: 'Switches'),
            const SizedBox(height: YahkSpacing.x2),
            ...switchIds.map((id) => _PinnedControlCard(
                  key: ValueKey(id),
                  entityId: id,
                  kind: _ControlKind.toggle,
                )),
            const SizedBox(height: YahkSpacing.x4),
          ],
          if (otherIds.isNotEmpty) ...[
            const _SectionHeader(title: 'Other'),
            const SizedBox(height: YahkSpacing.x2),
            ...otherIds.map((id) => _PinnedControlCard(
                  key: ValueKey(id),
                  entityId: id,
                  kind: _ControlKind.toggle,
                )),
          ],
        ],
      ),
    );
  }
}

enum _ControlKind { light, climate, toggle }

class _PinnedControlCard extends ConsumerWidget {
  final String entityId;
  final _ControlKind kind;

  const _PinnedControlCard({
    super.key,
    required this.entityId,
    required this.kind,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ha = ref.watch(homeAssistantServiceProvider);
    final entity =
        ref.watch(haEntityProvider(entityId)).valueOrNull ?? ha.entity(entityId);
    if (entity == null) return const SizedBox.shrink();

    final Widget card;
    switch (kind) {
      case _ControlKind.light:
        card = LightCard(
          entity: entity,
          onToggle: (value) => ha.callService(
            domain: 'light',
            service: value ? 'turn_on' : 'turn_off',
            entityId: entity.entityId,
          ),
          onBrightnessChanged: (value) => ha.callService(
            domain: 'light',
            service: 'turn_on',
            entityId: entity.entityId,
            data: {'brightness': value.round()},
          ),
        );
      case _ControlKind.climate:
        card = ClimateCard(
          entity: entity,
          onTemperatureChanged: (value) => ha.callService(
            domain: 'climate',
            service: 'set_temperature',
            entityId: entity.entityId,
            data: {'temperature': value},
          ),
          onModeChanged: (mode) => ha.callService(
            domain: 'climate',
            service: 'set_hvac_mode',
            entityId: entity.entityId,
            data: {'hvac_mode': mode},
          ),
        );
      case _ControlKind.toggle:
        card = _ToggleCard(
          entity: entity,
          onToggle: (value) => ha.callService(
            domain: entity.domain,
            service: value ? 'turn_on' : 'turn_off',
            entityId: entity.entityId,
          ),
        );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: YahkSpacing.x3),
      child: card,
    );
  }
}

class _EmptyState extends StatelessWidget {
  final YahkEmptyMascotKind mascot;
  final String title;
  final String subtitle;
  const _EmptyState({
    required this.mascot,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return ThemedBackground.photo(
      strength: TintStrength.medium,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            YahkEmptyMascot(mascot),
            const SizedBox(height: YahkSpacing.x3),
            Text(title, style: TextStyle(fontSize: YahkFont.title, color: c.textMuted)),
            const SizedBox(height: YahkSpacing.x2),
            Text(subtitle, style: TextStyle(fontSize: 14, color: c.textMuted)),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        fontSize: YahkFont.title, fontWeight: FontWeight.w500,
        color: context.yahkColors.textSecondary,
      ),
    );
  }
}

/// Simple toggle card for switch entities and other on/off domains.
class _ToggleCard extends StatelessWidget {
  final HaEntity entity;
  final ValueChanged<bool>? onToggle;
  const _ToggleCard({required this.entity, this.onToggle});

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Container(
      padding: const EdgeInsets.all(YahkSpacing.x4),
      decoration: BoxDecoration(
        color: entity.isOn
            ? c.accent.withValues(alpha: 0.12)
            : c.inkAt(0.05),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Icon(Icons.power_settings_new,
              color: entity.isOn ? c.accentText : c.textFaint, size: YahkIcon.sm),
          const SizedBox(width: YahkSpacing.x2),
          Expanded(
            child: Text(entity.name,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                overflow: TextOverflow.ellipsis),
          ),
          Switch(
            value: entity.isOn,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}
