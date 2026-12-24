import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/hub_config.dart';
import '../web_context.dart';
import 'debounced_edit.dart';
import 'setting_field.dart';
import '../../../app/theme/yahk_colors.dart';

/// Plain text input. Maps 1:1 to a string field on HubConfig via configPath.
///
/// Writes are debounced (300 ms) before persisting via
/// `hubConfigProvider.notifier.update`. Validation is optional and runs
/// on every keystroke; an error string returned from [validate] disables
/// the save and shows the message under the field.
class TextSettingField extends SettingField<String> {
  /// Optional validator. Return null when value is valid, error message
  /// otherwise.
  final String? Function(String value)? validate;

  const TextSettingField({
    required super.label,
    super.hint,
    super.configPath,
    this.validate,
  });

  @override
  Future<void> writeValue(WidgetRef ref, String value) async {
    final path = configPath;
    if (path == null) {
      throw StateError(
          'TextSettingField "$label" has no configPath and no writeValue override');
    }
    final notifier = ref.read(hubConfigProvider.notifier);
    await notifier.update((c) {
      return HubConfig.fromJson({...c.toJson(), path: value});
    });
  }

  @override
  Widget buildWidget(WidgetRef ref) {
    final config = ref.watch(hubConfigProvider);
    final current = readValue(config) ?? '';
    return _TextFieldRow(
      field: this,
      initialValue: current,
    );
  }

  @override
  String buildHtml(WebContext ctx) {
    final current = readValue(ctx.config) ?? '';
    final escaped = _escapeHtml(current);
    final escapedHint = hint == null ? '' : _escapeHtml(hint!);
    final placeholder = hint == null ? '' : 'placeholder="$escapedHint"';
    return '''
<div class="field">
  <label>${_escapeHtml(label)}</label>
  <input type="text"
         class="yahk-field"
         data-config-path="${configPath ?? ''}"
         value="$escaped"
         $placeholder>
</div>
''';
  }
}

class _TextFieldRow extends ConsumerStatefulWidget {
  final TextSettingField field;
  final String initialValue;
  const _TextFieldRow({required this.field, required this.initialValue});

  @override
  ConsumerState<_TextFieldRow> createState() => _TextFieldRowState();
}

class _TextFieldRowState extends ConsumerState<_TextFieldRow>
    with DebouncedEdit {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void didUpdateWidget(_TextFieldRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!edited && oldWidget.initialValue != widget.initialValue) {
      _controller.text = widget.initialValue;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final field = widget.field;
    final err = field.validate?.call(value);
    setState(() => _error = err);
    scheduleEdit(err == null ? () => field.writeValue(ref, value) : null);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.yahkColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.field.label,
            style: TextStyle(
              color: c.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _controller,
            style: TextStyle(color: c.text, fontSize: 14),
            decoration: InputDecoration(
              hintText: widget.field.hint,
              hintStyle: TextStyle(color: c.textMuted),
              errorText: _error,
              filled: true,
              fillColor: c.card,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.inkAt(0.10), width: 1),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.inkAt(0.10), width: 1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.accent, width: 1.5),
              ),
            ),
            onChanged: _onChanged,
          ),
        ],
      ),
    );
  }
}

String _escapeHtml(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
