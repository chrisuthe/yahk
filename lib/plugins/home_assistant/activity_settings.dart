import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/yahk_colors.dart';
import '../../config/activity_rule.dart';
import '../../config/hub_config.dart';
import '../../services/home_assistant_service.dart';
import '../framework/fields/ha_entity_picker_field.dart';
import '../framework/plugin_router.dart';
import '../framework/web_context.dart';

const _hint =
    'Show running activities silently on Home. Use a binary sensor '
    'that stays on through pauses and turns off between loads.';

enum _Action { save, remove, up, down }

// Apply a single edit to the current registry, not the possibly stale list
// from when the dialog or browser page opened.
Future<void> _change(
  HubConfigNotifier notifier,
  _Action action,
  String? id, {
  String entityId = '',
  String label = '',
  String icon = '',
}) => notifier.update((config) {
  final rules = [...config.activityRules];
  final index = rules.indexWhere((r) => r.id == id);
  if (index < 0 && (id != null || action != _Action.save)) {
    throw const FormatException('Activity no longer exists.');
  }
  switch (action) {
    case _Action.save:
      final rule = ActivityRule.edit(
        existing: index < 0 ? null : rules[index],
        entityId: entityId,
        label: label,
        icon: icon,
      );
      if (rules.any((r) => r.id != id && r.entityId == rule.entityId)) {
        throw const FormatException('That sensor is already in use.');
      }
      if (index < 0) {
        rules.add(rule);
      } else {
        rules[index] = rule;
      }
    case _Action.remove:
      rules.removeAt(index);
    case _Action.up:
    case _Action.down:
      final target = index + (action == _Action.up ? -1 : 1);
      if (target < 0 || target >= rules.length) {
        throw const FormatException('Cannot move activity further.');
      }
      rules.insert(target, rules.removeAt(index));
  }
  return config.copyWith(activityRules: rules);
});

class ActivitySettings extends ConsumerWidget {
  const ActivitySettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(hubConfigProvider.select((c) => c.activityRules));
    final colors = context.yahkColors;
    void edit([ActivityRule? rule]) => showDialog<void>(
      context: context,
      builder: (_) => _ActivityDialog(rule),
    );

    Widget action(
      ActivityRule rule,
      _Action op,
      IconData icon,
      String tooltip,
    ) => IconButton(
      tooltip: tooltip,
      icon: Icon(
        icon,
        color: op == _Action.remove ? colors.danger : colors.text,
      ),
      onPressed: () async {
        try {
          await _change(ref.read(hubConfigProvider.notifier), op, rule.id);
        } catch (_) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not update activities.')),
            );
          }
        }
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Activities', style: TextStyle(color: colors.text)),
            ),
            TextButton.icon(
              onPressed: edit,
              icon: const Icon(Icons.add),
              label: const Text('Add activity'),
            ),
          ],
        ),
        Text(_hint, style: TextStyle(color: colors.textSecondary)),
        for (final (index, rule) in rules.indexed)
          Row(
            children: [
              Expanded(
                child: Text(
                  '${rule.label} · ${ActivityRule.icons[rule.icon]}\n${rule.entityId}',
                  style: TextStyle(color: colors.text),
                ),
              ),
              if (index > 0)
                action(
                  rule,
                  _Action.up,
                  Icons.arrow_upward,
                  'Move ${rule.label} up',
                ),
              if (index + 1 < rules.length)
                action(
                  rule,
                  _Action.down,
                  Icons.arrow_downward,
                  'Move ${rule.label} down',
                ),
              IconButton(
                tooltip: 'Edit ${rule.label}',
                icon: Icon(Icons.edit, color: colors.text),
                onPressed: () => edit(rule),
              ),
              action(
                rule,
                _Action.remove,
                Icons.delete_outline,
                'Remove ${rule.label}',
              ),
            ],
          ),
      ],
    );
  }
}

class _ActivityDialog extends ConsumerStatefulWidget {
  final ActivityRule? rule;
  const _ActivityDialog(this.rule);

  @override
  ConsumerState<_ActivityDialog> createState() => _ActivityDialogState();
}

class _ActivityDialogState extends ConsumerState<_ActivityDialog> {
  late String entity = widget.rule?.entityId ?? '';
  late String label = widget.rule?.label ?? '';
  late String icon = widget.rule?.icon ?? 'activity';
  String? error;
  bool saving = false;

  Future<void> _save() async {
    setState(() => saving = true);
    try {
      await _change(
        ref.read(hubConfigProvider.notifier),
        _Action.save,
        widget.rule?.id,
        entityId: entity,
        label: label,
        icon: icon,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = e is FormatException ? e.message : 'Could not save activity.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sensors = ref
        .watch(homeAssistantServiceProvider)
        .entities
        .values
        .where((e) => e.domain == 'binary_sensor');
    return AlertDialog(
      title: Text(widget.rule == null ? 'Add activity' : 'Edit activity'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Autocomplete<String>(
              initialValue: TextEditingValue(text: entity),
              optionsBuilder: (value) {
                final query = value.text.toLowerCase();
                return sensors
                    .where(
                      (e) =>
                          e.entityId.contains(query) ||
                          e.name.toLowerCase().contains(query),
                    )
                    .map((e) => e.entityId);
              },
              onSelected: (value) => entity = value,
              fieldViewBuilder: (context, controller, focus, submit) =>
                  TextField(
                    controller: controller,
                    focusNode: focus,
                    onChanged: (value) => entity = value,
                    onSubmitted: (_) => submit(),
                    decoration: const InputDecoration(
                      labelText: 'Running sensor',
                      hintText: 'binary_sensor.washer_running',
                    ),
                  ),
            ),
            TextFormField(
              initialValue: label,
              decoration: const InputDecoration(labelText: 'Display name'),
              onChanged: (value) => label = value,
            ),
            DropdownButtonFormField<String>(
              initialValue: icon,
              decoration: const InputDecoration(labelText: 'Icon'),
              items: [
                for (final entry in ActivityRule.icons.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) => icon = value!,
            ),
            if (error != null)
              Text(error!, style: TextStyle(color: context.yahkColors.danger)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

void registerActivityRoutes(PluginRouter router) {
  router.get('activities', (req) => req.respondJson(req.config.activityRules));
  router.post('activities', (req) async {
    final body = req.body;
    final action = _Action.values
        .where((a) => a.name == body['action'])
        .firstOrNull;
    final id = body['id'];
    if (action == null || (id != null && id is! String)) {
      return req.respondError(400, 'Invalid activity edit.');
    }
    String field(String key) => body[key] is String ? body[key] as String : '';
    try {
      await _change(
        req.configNotifier,
        action,
        id as String?,
        entityId: field('entityId'),
        label: field('label'),
        icon: field('icon'),
      );
    } on FormatException catch (e) {
      return req.respondError(400, e.message);
    }
    await req.respondJson(req.configNotifier.current.activityRules);
  });
}

String activitySettingsHtml(WebContext ctx) {
  final picker = const HaEntityPickerField.form(
    formId: 'activity',
    label: 'Running sensor',
    hint: 'binary_sensor.washer_running',
    domains: 'binary_sensor',
  ).buildHtml(ctx);
  final options = ActivityRule.icons.entries
      .map((e) => '<option value="${e.key}">${e.value}</option>')
      .join();
  return '''
<section data-config-path="activityRules">
  <h3>Activities</h3>
  <p>$_hint</p>
  <div id="activity-list"></div>
  <button id="activity-add">Add activity</button>
  <div id="activity-editor" hidden>
    $picker
    <div class="field"><label for="activity-label">Display name</label>
      <input id="activity-label" type="text"></div>
    <div class="field"><label for="activity-icon">Icon</label>
      <select id="activity-icon">$options</select></div>
    <button id="activity-save">Save</button>
    <button id="activity-cancel">Cancel</button>
  </div>
  <div id="activity-status" role="status"></div>
</section>
<script>$_activityScript</script>
''';
}

const _activityScript = r'''
document.addEventListener('DOMContentLoaded', () => {
  const el = name => document.getElementById('activity-' + name);
  const sensor = document.getElementById('haep-activity-input');
  let editing = null;
  function edit(rule) {
    editing = rule ? rule.id : null;
    sensor.value = rule ? rule.entityId : '';
    const search = document.getElementById('haep-activity-search');
    search.value = '';
    search.dispatchEvent(new Event('input'));
    const status = document.getElementById('haep-activity-status');
    if (status.textContent.startsWith('Selected:')) status.textContent = '';
    el('label').value = rule ? rule.label : '';
    el('icon').value = rule ? rule.icon : 'activity';
    el('editor').hidden = false;
    el('status').textContent = '';
    sensor.focus();
  }
  function render(rules) {
    el('list').replaceChildren();
    rules.forEach((rule, i) => {
      const row = document.createElement('div');
      row.className = 'field';
      row.textContent = rule.label + ' · ' + rule.icon + ' · ' + rule.entityId + ' ';
      function button(label, action) {
        const btn = document.createElement('button');
        btn.textContent = label;
        btn.onclick = () => action === 'edit' ? edit(rule) : update({action, id: rule.id});
        row.append(btn);
      }
      if (i > 0) button('Move up', 'up');
      if (i + 1 < rules.length) button('Move down', 'down');
      button('Edit', 'edit');
      button('Remove', 'remove');
      el('list').append(row);
    });
  }
  async function update(body) {
    const section = el('list').parentElement;
    section.inert = true;
    try {
      const response = await fetch(window.__YAHK_PLUGIN_PREFIX__ + '/activities', {
        method: body ? 'POST' : 'GET',
        headers: {'Authorization': 'Bearer ' + window.__YAHK_BEARER__, 'Content-Type': 'application/json'},
        body: body ? JSON.stringify(body) : undefined,
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || 'Cannot update activities.');
      render(result);
      el('status').textContent = '';
      if (body && (body.action === 'save' || (body.action === 'remove' && editing === body.id))) {
        el('editor').hidden = true;
      }
    } catch (e) {
      el('status').textContent = e.message;
    } finally {
      section.inert = false;
    }
  }
  el('add').onclick = () => edit(null);
  el('cancel').onclick = () => { el('editor').hidden = true; el('status').textContent = ''; };
  el('save').onclick = () => update({action: 'save', id: editing, entityId: sensor.value,
    label: el('label').value, icon: el('icon').value});
  update();
});
''';
