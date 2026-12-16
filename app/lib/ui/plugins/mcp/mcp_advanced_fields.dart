// The options only a server's own entry sets: how its tools load, its
// timeouts, how it reconnects, and an OAuth server's timeouts. A server in the
// Host's settings writes them with the rest of its entry; a custom server's
// page writes only the ones the person changed.

import 'package:dsh_client/dsh_client.dart' show SettingsOp;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';
import '../../providers/provider_widgets.dart' show FormFieldBlock, FormFieldGroup;
import '../../settings/settings_widgets.dart';
import '../../theme/theme.dart';

/// The longest timer the Host takes, in milliseconds.
const _maxMs = 2147483647;

Map<String, Object?> _map(Object? value) => value is Map ? value.cast<String, Object?>() : const {};

String _secondsText(Object? ms) => switch (ms) {
  final int v when v % 1000 == 0 => '${v ~/ 1000}',
  final num v => '${v / 1000}',
  _ => '',
};

TextEditingController _seconds(Object? ms) => TextEditingController(text: _secondsText(ms));

/// Seconds as milliseconds: null when empty (the Host's default), -1 when not
/// a positive number, -2 when longer than the Host takes.
int? _ms(TextEditingController field) {
  final text = field.text.trim();
  if (text.isEmpty) return null;
  final value = double.tryParse(text);
  if (value == null || value <= 0) return -1;
  final ms = value * 1000;
  if (!ms.isFinite || ms > _maxMs) return -2;
  return ms.round() < 1 ? -1 : ms.round();
}

/// Puts [field]'s milliseconds in [into] under [key] (none when empty); the
/// reason it is not a timeout the Host takes, else null.
String? _setMs(Map<String, Object?> into, String key, TextEditingController field, L10n l10n) {
  switch (_ms(field)) {
    case null:
      into.remove(key);
    case -1:
      return l10n.mcpPositiveSeconds;
    case -2:
      return l10n.mcpSecondsTooLong;
    case final int ms:
      into[key] = ms;
  }
  return null;
}

/// Puts what a field holds into an entry; the reason it cannot, else null.
typedef _Put = String? Function(Map<String, Object?> into, String key, TextEditingController field, L10n l10n);

/// Puts [field]'s number of tries in [into] under [key] (none when empty); the
/// reason it is not one the Host takes, else null.
String? _setCount(Map<String, Object?> into, String key, TextEditingController field, L10n l10n) {
  final text = field.text.trim();
  final count = int.tryParse(text);
  if (text.isEmpty) {
    into.remove(key);
  } else if (count == null || count < 1) {
    return l10n.mcpWholeNumber;
  } else {
    into[key] = count;
  }
  return null;
}

/// The Host refuses a first reconnect wait longer than the longest one.
bool _inOrder(Map<String, Object?> reconnect) {
  final first = reconnect['initialDelayMs'], longest = reconnect['maxDelayMs'];
  return (first is num ? first : 500) <= (longest is num ? longest : 30000);
}

class McpAdvancedFields {
  /// [inherited]: what the layers below hold, which an emptied field falls
  /// back to; the fields show it, else the Host's defaults.
  McpAdvancedFields(this.entry, {this.inherited = const {}})
    : onDemand = entry['toolLoading'] == 'on-demand',
      reconnects = _map(entry['reconnect'])['enabled'] != false {
    _initial = {for (final t in texts) t: t.text};
  }

  /// The entry as read: what the fields start from and what they keep.
  final Map<String, Object?> entry;
  final Map<String, Object?> inherited;
  late final Map<String, Object?> _reconnect = _map(entry['reconnect']);
  late final Map<String, Object?> _oauth = _map(entry['oauth']);

  late final toolCall = _seconds(entry['toolCallTimeoutMs']);
  late final startup = _seconds(entry['startupTimeoutMs']);
  late final close = _seconds(entry['closeTimeoutMs']);
  late final attempts = TextEditingController(
    text: _reconnect['maxAttempts'] is num ? '${_reconnect['maxAttempts']}' : '',
  );
  late final initialDelay = _seconds(_reconnect['initialDelayMs']);
  late final maxDelay = _seconds(_reconnect['maxDelayMs']);
  late final requestTimeout = _seconds(_oauth['requestTimeoutMs']);
  late final authorizationTimeout = _seconds(_oauth['authorizationTimeoutMs']);

  bool onDemand;
  bool reconnects;
  late final Map<TextEditingController, String> _initial;

  List<TextEditingController> get texts => [
    toolCall,
    startup,
    close,
    attempts,
    initialDelay,
    maxDelay,
    requestTimeout,
    authorizationTimeout,
  ];

  /// What a page compares to know whether anything changed.
  List<Object?> get signature => [for (final t in texts) t.text, onDemand, reconnects];

  void dispose() {
    for (final t in texts) {
      t.dispose();
    }
  }

  List<(String, TextEditingController)> get _timeouts => [
    ('toolCallTimeoutMs', toolCall),
    ('startupTimeoutMs', startup),
    ('closeTimeoutMs', close),
  ];

  List<(String, TextEditingController)> get _oauthTimeouts => [
    ('requestTimeoutMs', requestTimeout),
    ('authorizationTimeoutMs', authorizationTimeout),
  ];

  List<(String, TextEditingController, _Put)> get _reconnectFields => [
    ('maxAttempts', attempts, _setCount),
    ('initialDelayMs', initialDelay, _setMs),
    ('maxDelayMs', maxDelay, _setMs),
  ];

  /// Writes the options into [into], a whole entry; the first problem, else
  /// null.
  String? writeInto(Map<String, Object?> into, L10n l10n) {
    final problems = <String>[];
    into['toolLoading'] = onDemand ? 'on-demand' : 'eager';
    for (final (key, field) in _timeouts) {
      if (_setMs(into, key, field, l10n) case final problem?) problems.add(problem);
    }
    final reconnect = {..._reconnect, 'enabled': reconnects};
    for (final (key, field, put) in _reconnectFields) {
      if (put(reconnect, key, field, l10n) case final problem?) problems.add(problem);
    }
    if (!_inOrder(reconnect)) problems.add(l10n.mcpReconnectOrder);
    into['reconnect'] = reconnect;
    return problems.firstOrNull;
  }

  /// Writes an OAuth server's timeouts into its [oauth] options.
  String? writeOAuthInto(Map<String, Object?> oauth, L10n l10n) {
    final problems = [for (final (key, field) in _oauthTimeouts) ?_setMs(oauth, key, field, l10n)];
    return problems.firstOrNull;
  }

  /// One operation for each option the person changed, or the first problem.
  /// An emptied field is unset, which puts back what the layers below hold.
  ({List<SettingsOp> ops, String? problem}) changes(L10n l10n) {
    final ops = <SettingsOp>[];
    final problems = <String>[];
    bool changed(TextEditingController field) => field.text != _initial[field];
    if (onDemand != (entry['toolLoading'] == 'on-demand')) {
      ops.add(SettingsOp.set(const ['toolLoading'], onDemand ? 'on-demand' : 'eager'));
    }
    // The reconnect section as it will be, to check its waits as the Host will.
    final reconnect = {..._reconnect};
    final reconnectBelow = _map(inherited['reconnect']);
    var reconnectChanged = reconnects != (_reconnect['enabled'] != false);
    if (reconnectChanged) ops.add(SettingsOp.set(const ['reconnect', 'enabled'], reconnects));
    for (final (path, key, field, put) in [
      for (final (key, field) in _timeouts) (const <String>[], key, field, _setMs),
      for (final (key, field) in _oauthTimeouts) (const ['oauth'], key, field, _setMs),
      for (final (key, field, put) in _reconnectFields) (const ['reconnect'], key, field, put),
    ]) {
      if (!changed(field)) continue;
      final value = <String, Object?>{};
      if (put(value, key, field, l10n) case final problem?) {
        problems.add(problem);
        continue;
      }
      ops.add(value.containsKey(key) ? SettingsOp.set([...path, key], value[key]) : SettingsOp.unset([...path, key]));
      if (path.firstOrNull != 'reconnect') continue;
      reconnectChanged = true;
      final now = value.containsKey(key) ? value[key] : reconnectBelow[key];
      if (now == null) {
        reconnect.remove(key);
      } else {
        reconnect[key] = now;
      }
    }
    if (reconnectChanged && !_inOrder(reconnect)) problems.add(l10n.mcpReconnectOrder);
    return problems.isEmpty ? (ops: ops, problem: null) : (ops: const [], problem: problems.first);
  }

  /// Tool loading, timeouts and reconnecting, as settings sections.
  /// What an emptied field falls back to, as the field shows it.
  String _fallback(Map<String, Object?> from, String key, String hostDefault) =>
      from[key] is num ? _secondsText(from[key]) : hostDefault;

  List<Widget> sections(BuildContext context, {required bool busy, required void Function(VoidCallback) choose}) {
    final l10n = context.l10n;
    final mono = _mono(context);
    final reconnectBelow = _map(inherited['reconnect']);
    return [
      SettingsSection(
        title: l10n.mcpToolLoading,
        footer: Text(l10n.mcpToolLoadingHint),
        children: [
          FormFieldGroup(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SegmentedPill<bool>(
                  segments: [
                    PillSegment(false, l10n.mcpToolLoadingEager),
                    PillSegment(true, l10n.mcpToolLoadingOnDemand),
                  ],
                  selected: onDemand,
                  onChanged: busy ? (_) {} : (v) => choose(() => onDemand = v),
                ),
              ),
            ],
          ),
        ],
      ),
      SettingsSection(
        title: l10n.mcpTimeouts,
        footer: Text(l10n.mcpDefaultsHint),
        children: [
          FormFieldGroup(
            children: [
              _field(l10n.mcpTimeoutToolCall, toolCall, _fallback(inherited, 'toolCallTimeoutMs', '60'), busy, mono),
              _field(l10n.mcpTimeoutStartup, startup, _fallback(inherited, 'startupTimeoutMs', '30'), busy, mono),
              _field(l10n.mcpTimeoutClose, close, _fallback(inherited, 'closeTimeoutMs', '5'), busy, mono),
            ],
          ),
        ],
      ),
      SettingsSection(
        title: l10n.mcpReconnect,
        children: [
          SettingsSwitchTile(
            title: l10n.mcpReconnectOn,
            value: reconnects,
            onChanged: busy ? null : (v) => choose(() => reconnects = v),
          ),
          if (reconnects)
            FormFieldGroup(
              children: [
                FormFieldBlock(
                  label: l10n.mcpReconnectAttempts,
                  child: TextField(
                    controller: attempts,
                    enabled: !busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    style: mono,
                    decoration: InputDecoration(
                      hintText: reconnectBelow['maxAttempts'] is num ? '${reconnectBelow['maxAttempts']}' : '10',
                    ),
                  ),
                ),
                _field(
                  l10n.mcpReconnectFirst,
                  initialDelay,
                  _fallback(reconnectBelow, 'initialDelayMs', '0.5'),
                  busy,
                  mono,
                ),
                _field(l10n.mcpReconnectLongest, maxDelay, _fallback(reconnectBelow, 'maxDelayMs', '30'), busy, mono),
              ],
            ),
        ],
      ),
    ];
  }

  /// An OAuth server's timeout fields.
  List<Widget> oauthFields(BuildContext context, {required bool busy}) {
    final l10n = context.l10n;
    final mono = _mono(context);
    final below = _map(inherited['oauth']);
    return [
      _field(l10n.mcpOAuthRequestTimeout, requestTimeout, _fallback(below, 'requestTimeoutMs', '10'), busy, mono),
      _field(l10n.mcpOAuthWait, authorizationTimeout, _fallback(below, 'authorizationTimeoutMs', '600'), busy, mono),
    ];
  }

  static TextStyle _mono(BuildContext context) =>
      AppType.mono(size: 15, color: Theme.of(context).colorScheme.onSurface, height: 1.4);

  static Widget _field(String label, TextEditingController field, String fallback, bool busy, TextStyle mono) =>
      FormFieldBlock(
        label: label,
        child: TextField(
          controller: field,
          enabled: !busy,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          style: mono,
          decoration: InputDecoration(hintText: fallback),
        ),
      );
}
