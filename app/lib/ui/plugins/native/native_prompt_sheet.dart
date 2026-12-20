// Lightweight modal input sheet for a v1.5 `prompt` effect (1–3 fields:
// text, number, toggle, select; password fields are rejected at parse time).
// Always shows plugin provenance so a plugin cannot impersonate app dialogs.

import 'package:dsh_client/dsh_client.dart' show DshGoPromptEffect, DshGoPromptField;
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../../plugins/native/native_icons.dart';
import '../../common/app_sheet.dart';
import '../../common/list_page_row.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// Opens a modal sheet collecting 1–3 structured fields for [prompt].
/// Returns the validated field values map on submit, or null when cancelled.
Future<Map<String, Object?>?> showNativePromptSheet(
  BuildContext context, {
  required String pluginTitle,
  String? pluginIcon,
  required DshGoPromptEffect prompt,
}) => showAppSheet<Map<String, Object?>>(
  context,
  isScrollControlled: true,
  builder: (sheet) => _NativePromptSheet(pluginTitle: pluginTitle, pluginIcon: pluginIcon, prompt: prompt),
);

class _NativePromptSheet extends StatefulWidget {
  const _NativePromptSheet({required this.pluginTitle, this.pluginIcon, required this.prompt});

  final String pluginTitle;
  final String? pluginIcon;
  final DshGoPromptEffect prompt;

  @override
  State<_NativePromptSheet> createState() => _NativePromptSheetState();
}

class _NativePromptSheetState extends State<_NativePromptSheet> {
  final _controllers = <String, TextEditingController>{};
  final _toggles = <String, bool>{};
  final _selects = <String, String?>{};
  final _errors = <String, String>{};

  @override
  void initState() {
    super.initState();
    for (final field in widget.prompt.fields) {
      switch (field.kind) {
        case 'text':
          _controllers[field.name] = TextEditingController(
            text: field.defaultValue is String ? field.defaultValue as String : '',
          );
        case 'number':
          final initial = field.defaultValue is num ? '${field.defaultValue}' : '';
          _controllers[field.name] = TextEditingController(text: initial);
        case 'toggle':
          _toggles[field.name] = field.defaultValue == true;
        case 'select':
          final def = field.defaultValue is String ? field.defaultValue as String : null;
          final validDef = def != null && field.options.any((o) => o.value == def) ? def : null;
          _selects[field.name] = validDef ?? (field.required && field.options.isNotEmpty ? field.options.first.value : null);
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final l10n = context.l10n;
    final errors = <String, String>{};
    final values = <String, Object?>{};
    for (final field in widget.prompt.fields) {
      switch (field.kind) {
        case 'text':
          final raw = _controllers[field.name]!.text;
          if (field.required && raw.trim().isEmpty) {
            errors[field.name] = l10n.plugInputRequired;
          } else if (field.maxLength != null && raw.runes.length > field.maxLength!) {
            errors[field.name] = l10n.plugInputLength(0, field.maxLength!);
          } else {
            values[field.name] = raw;
          }
        case 'number':
          final raw = _controllers[field.name]!.text.trim();
          if (raw.isEmpty) {
            if (field.required) {
              errors[field.name] = l10n.plugInputRequired;
            } else {
              values[field.name] = null;
            }
          } else {
            final parsed = num.tryParse(raw);
            if (parsed == null || !parsed.isFinite) {
              errors[field.name] = l10n.plugInputNumber;
            } else if ((field.min != null && parsed < field.min!) || (field.max != null && parsed > field.max!)) {
              errors[field.name] = l10n.plugInputBounds(
                field.min?.toString() ?? '-∞',
                field.max?.toString() ?? '∞',
              );
            } else {
              values[field.name] = parsed;
            }
          }
        case 'toggle':
          values[field.name] = _toggles[field.name] ?? false;
        case 'select':
          final chosen = _selects[field.name];
          if (field.required && (chosen == null || chosen.isEmpty)) {
            errors[field.name] = l10n.plugInputRequired;
          } else {
            values[field.name] = chosen;
          }
      }
    }
    if (errors.isNotEmpty) {
      setState(() {
        _errors
          ..clear()
          ..addAll(errors);
      });
      return;
    }
    Feel.tick();
    Navigator.of(context).pop(values);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final icon = nativeIcon(widget.pluginIcon) ?? AppIcons.plugin;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(widget.prompt.title, maxLines: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: kSheetGutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 14, color: colors.textTertiary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            l10n.plugslotsPluginSource(widget.pluginTitle),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                          ),
                        ),
                      ],
                    ),
                    if (widget.prompt.description case final desc? when desc.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(desc, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 16),
                    for (final field in widget.prompt.fields) ...[
                      _buildField(context, field),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          key: const ValueKey('native-prompt-cancel'),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(l10n.plugslotsPromptCancel),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const ValueKey('native-prompt-submit'),
                          onPressed: _submit,
                          child: Text(widget.prompt.submitLabel ?? l10n.plugslotsPromptSubmit),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildField(BuildContext context, DshGoPromptField field) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final error = _errors[field.name];
    switch (field.kind) {
      case 'text' || 'number':
        return TextField(
          key: ValueKey('native-prompt-field-${field.name}'),
          controller: _controllers[field.name],
          keyboardType: field.kind == 'number'
              ? const TextInputType.numberWithOptions(decimal: true, signed: true)
              : TextInputType.text,
          maxLength: field.kind == 'text' ? (field.maxLength ?? 500) : null,
          decoration: InputDecoration(
            labelText: field.label,
            hintText: field.placeholder,
            errorText: error,
            counterText: '',
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) {
            if (_errors.containsKey(field.name)) setState(() => _errors.remove(field.name));
          },
        );
      case 'toggle':
        final value = _toggles[field.name] ?? false;
        void set(bool next) => setState(() => _toggles[field.name] = next);
        return ListPageCard(
          margin: EdgeInsets.zero,
          children: [
            MergeSemantics(
              child: ListPageRow(
                key: ValueKey('native-prompt-field-${field.name}'),
                title: field.label,
                onTap: () => set(!value),
                trailing: Switch.adaptive(value: value, onChanged: feelToggle(set)),
              ),
            ),
          ],
        );
      case 'select':
        final selected = _selects[field.name];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(field.label, style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in field.options)
                  ChoiceChip(
                    key: ValueKey('native-prompt-opt-${field.name}-${option.value}'),
                    label: Text(option.label),
                    selected: selected == option.value,
                    onSelected: (_) {
                      Feel.tick();
                      setState(() {
                        _selects[field.name] = option.value;
                        _errors.remove(field.name);
                      });
                    },
                  ),
              ],
            ),
            if (error != null) ...[
              const SizedBox(height: 4),
              Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
            ],
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }
}
