import 'package:flutter/material.dart';

import '../../app/theme/yahk_colors.dart';
import '../../app/tokens/tokens.dart';
import 'service_link_card.dart';

/// Connection state displayed by [ConnectionStatusCard].
enum ConnectionCardState {
  /// Required connection fields are missing (or incomplete). Renders [fields]
  /// directly, expanded.
  notConfigured,

  /// Configured and connected (or config-complete for non-live integrations).
  connected,

  /// Configured live integration currently attempting to connect.
  connecting,

  /// Configured live integration currently disconnected.
  disconnected,
}

/// Shared on-device connection card for server integrations.
///
/// When [state] is [ConnectionCardState.notConfigured], renders [fields]
/// directly (plus optional [helperText]) so first-time setup is immediate.
/// Once configured, collapses [fields] into a compact status bar showing the
/// live/configured state and target host, with a `"Connection"` / `"Hide"`
/// toggle and an optional `"Disconnect"` action inside the expanded body.
class ConnectionStatusCard extends StatefulWidget {
  final ConnectionCardState state;
  final String url;
  final List<Widget> fields;
  final String? helperText;
  final VoidCallback? onDisconnect;

  const ConnectionStatusCard({
    super.key,
    required this.state,
    required this.url,
    required this.fields,
    this.helperText,
    this.onDisconnect,
  });

  @override
  State<ConnectionStatusCard> createState() => _ConnectionStatusCardState();
}

class _ConnectionStatusCardState extends State<ConnectionStatusCard> {
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant ConnectionStatusCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state == ConnectionCardState.notConfigured && _expanded) {
      _expanded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;

    if (widget.state == ConnectionCardState.notConfigured) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...widget.fields,
          if (widget.helperText != null) ...[
            const SizedBox(height: YahkSpacing.x3),
            Text(
              widget.helperText!,
              style: TextStyle(fontSize: YahkFont.body, color: c.textMuted),
            ),
          ],
        ],
      );
    }

    final host = formatHostLabel(widget.url);
    final (dotColor, statusLabel) = switch (widget.state) {
      ConnectionCardState.connected => (
          c.success,
          host.isNotEmpty ? 'Connected to $host' : 'Connected',
        ),
      ConnectionCardState.connecting => (
          c.warning,
          host.isNotEmpty ? 'Connecting to $host…' : 'Connecting…',
        ),
      ConnectionCardState.disconnected => (
          c.danger,
          host.isNotEmpty ? 'Disconnected — $host' : 'Disconnected',
        ),
      ConnectionCardState.notConfigured => (c.textMuted, ''),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: YahkSpacing.x4,
        vertical: YahkSpacing.x3,
      ),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.inkAt(0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: YahkSpacing.x2),
              Expanded(
                child: Text(
                  statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: YahkFont.body,
                    fontWeight: FontWeight.w500,
                    color: c.text,
                  ),
                ),
              ),
              const SizedBox(width: YahkSpacing.x2),
              OutlinedButton.icon(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(
                  _expanded ? Icons.expand_less : Icons.tune,
                  size: 16,
                  color: c.text,
                ),
                label: Text(
                  _expanded ? 'Hide' : 'Connection',
                  style: TextStyle(
                    fontSize: YahkFont.caption,
                    color: c.text,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: c.inkAt(0.18)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: YahkSpacing.x3,
                    vertical: YahkSpacing.x1,
                  ),
                  minimumSize: const Size(0, 34),
                ),
              ),
            ],
          ),
          if (_expanded) ...[
            const SizedBox(height: YahkSpacing.x3),
            Divider(height: 1, color: c.inkAt(0.10)),
            const SizedBox(height: YahkSpacing.x3),
            ...widget.fields,
            if (widget.onDisconnect != null) ...[
              const SizedBox(height: YahkSpacing.x2),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() => _expanded = false);
                    widget.onDisconnect!();
                  },
                  icon: Icon(Icons.link_off, size: 16, color: c.danger),
                  label: Text(
                    'Disconnect',
                    style: TextStyle(color: c.danger),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
