import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/theme/yahk_colors.dart';
import '../../config/hub_config.dart';
import '../../plugins/network/network_plugin.dart' show deviceIpProvider;
import '../../services/calendar_import.dart';
import '../../services/hostname_service.dart';

Future<void> showCalendarImportDialog(BuildContext context, WidgetRef ref) {
  ref.invalidate(deviceIpProvider);
  return showDialog<void>(
    context: context,
    builder: (_) => const _CalendarImportDialog(),
  );
}

class _CalendarImportDialog extends ConsumerStatefulWidget {
  const _CalendarImportDialog();

  @override
  ConsumerState<_CalendarImportDialog> createState() =>
      _CalendarImportDialogState();
}

class _CalendarImportDialogState extends ConsumerState<_CalendarImportDialog> {
  late final Timer _expiry;
  String? _code;

  @override
  void initState() {
    super.initState();
    _code = ref.read(calendarImportProvider).issueCode();
    _expiry = Timer(
      const Duration(minutes: 5),
      () => setState(() => _code = null),
    );
  }

  @override
  void dispose() {
    _expiry.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      hubConfigProvider.select((c) => c.calendarImportGeneration),
      (_, _) => setState(() => _code = null),
    );
    final address = ref.watch(deviceIpProvider);
    final ip = address.asData?.value;
    final local = localPortalUrl(ref.watch(hostnameProvider));
    final urls = [
      if (ip != null) 'http://$ip:8090/calendar/import',
      if (local != null) '$local/calendar/import',
    ];
    final colors = context.yahkColors;
    return AlertDialog(
      scrollable: true,
      title: const Text('Import from phone', textAlign: TextAlign.center),
      content: SizedBox(
        width: 456,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_code == null)
              const Text('Code expired or revoked. Reopen to pair again.')
            else if (address.isLoading)
              const CircularProgressIndicator()
            else if (urls.isEmpty)
              const Text(
                'Connect this kiosk to your home network and try again.',
              )
            else ...[
              const Text(
                'Scan on your home Wi-Fi',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              SizedBox.square(
                dimension: 264,
                child: QrImageView(
                  data: '${urls.first}#code=${Uri.encodeComponent(_code!)}',
                  backgroundColor:
                      Colors.white, // theme-exempt: QR needs a white field
                  padding: const EdgeInsets.all(24),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'One use · 5 minutes',
                style: TextStyle(
                  color: colors.accentText,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 18),
              for (final url in urls)
                Text(
                  url,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.text),
                ),
              const SizedBox(height: 12),
              Text(
                'Bookmark the scanned page for 30 days of access. '
                'Reserve the kiosk IP in your router to keep it working.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textMuted, fontSize: 14),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
