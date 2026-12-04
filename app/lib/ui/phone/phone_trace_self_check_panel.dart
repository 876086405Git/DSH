import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../phone/trace/phone_trace_channel.dart';
import '../../phone/trace/phone_trace_self_check.dart';
import '../../phone/trace/phone_trace_self_check_commands.dart';
import '../common/list_page_row.dart';
import 'phone_widgets.dart';

/// The local three-read diagnostic is separate from the background self-check report.
class PhoneTraceSelfCheckPanel extends StatefulWidget {
  const PhoneTraceSelfCheckPanel({super.key});

  @override
  State<PhoneTraceSelfCheckPanel> createState() => _PhoneTraceSelfCheckPanelState();
}

class _PhoneTraceSelfCheckPanelState extends State<PhoneTraceSelfCheckPanel> {
  static const _commands = PhoneTraceSelfCheckCommands();
  static const _trace = PhoneTraceChannel();
  late final AppLifecycleListener _lifecycle;
  PhoneTraceSelfCheckSnapshot? _snapshot;
  String? _handle;
  bool _handleForLatestStart = false;
  String? _reason;
  bool _pending = false;
  bool _visible = true;
  int _generation = 0;
  int _readRevision = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _visible = state == AppLifecycleState.resumed;
        _timer?.cancel();
        if (_visible) {
          if (!_pending) unawaited(_read());
        } else if (_handle case final handle?) {
          unawaited(_cancelQuietly(handle));
        }
      },
    );
  }

  Future<void> _cancelQuietly(String handle) async {
    try {
      await _commands.cancel(handle);
    } on Exception {
      /* A failed command is not a cancellation receipt. */
    }
  }

  @override
  void dispose() {
    _generation++;
    _timer?.cancel();
    _lifecycle.dispose();
    if (_handle case final handle?) unawaited(_cancelQuietly(handle));
    super.dispose();
  }

  Future<void> _start() async {
    if (_pending || _snapshot?.active == true) return;
    final generation = ++_generation;
    _timer?.cancel();
    setState(() {
      _pending = true;
      if (_snapshot?.active == false) _handle = null;
      // An unresolved older handle can still be polled and cancelled after a refused start.
      _handleForLatestStart = false;
      _snapshot = null;
      _reason = null;
    });
    try {
      final started = await _commands.start();
      if (!mounted || generation != _generation) {
        if (started.runHandle case final handle?) await _cancelQuietly(handle);
        return;
      }
      setState(() {
        _pending = false;
        if (started.runHandle case final handle?) {
          _handle = handle;
          _handleForLatestStart = true;
        }
        _reason = started.reason;
      });
      if (!_visible && started.runHandle != null) await _cancelQuietly(started.runHandle!);
      if (_visible) await _read();
    } on Exception catch (error) {
      if (mounted && generation == _generation) {
        setState(() {
          _pending = false;
          _reason = error is FormatException ? 'invalid' : 'unavailable';
        });
      }
    }
  }

  Future<void> _cancel() async {
    final handle = _handle;
    if (_pending || handle == null) return;
    final generation = ++_generation;
    _timer?.cancel();
    setState(() => _pending = true);
    await _cancelQuietly(handle);
    if (!mounted || generation != _generation) return;
    setState(() => _pending = false);
    if (_visible) await _read();
  }

  Future<void> _read() async {
    final handle = _handle;
    if (handle == null || _pending || !_visible) return;
    _timer?.cancel();
    final generation = _generation;
    final revision = ++_readRevision;
    try {
      final snapshot = await _trace.readSelfCheck(handle);
      if (!mounted || generation != _generation || revision != _readRevision) return;
      if (_handleForLatestStart) {
        setState(() {
          _snapshot = snapshot;
          _reason = snapshot?.reason ?? (snapshot == null ? 'invalid' : null);
        });
      } else if (snapshot?.active == false) {
        setState(() => _handle = null);
      }
      if (snapshot?.active == true && _visible) {
        _timer = Timer(const Duration(milliseconds: 500), () => unawaited(_read()));
      }
    } on Exception catch (error) {
      if (mounted && generation == _generation && revision == _readRevision && _handleForLatestStart) {
        setState(() {
          _snapshot = null;
          _reason = error is FormatException ? 'invalid' : 'unavailable';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final snapshot = _snapshot;
    final unknown = l10n.phoneSelfCheckStepState('unknown');
    String ms(int? value) => value == null ? unknown : '$value ms';
    final state = _pending || snapshot?.active == true
        ? 'running'
        : snapshot?.state == 'cancelled'
        ? 'cancelled'
        : snapshot?.timingConsistent == true && _reason == null
        ? 'pass'
        : snapshot?.timingConsistent == false
        ? 'fail'
        : snapshot == null && _reason == null
        ? 'not_run'
        : 'unknown';
    return PhoneOptionsFold(
      key: const ValueKey('trace-self-check'),
      title: '${l10n.phoneControlReadScreen} ×3',
      children: [
        ListPageCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.phoneTraceSelfCheckScope),
                  Text(l10n.phoneSelfCheckPartial),
                  Text(l10n.phoneTraceSelfCheckTiming),
                  const SizedBox(height: 8),
                  Text(l10n.phoneSelfCheckStepState(state), key: const ValueKey('trace-self-check-state')),
                  if (_reason != null) Text(l10n.phoneSelfCheckReason(_reason!)),
                  if (snapshot != null) ...[
                    Text('${snapshot.completedReads}/3'),
                    for (final read in snapshot.reads)
                      Text(
                        't${const ['₁', '₂', '₃'][read.index]} = ${ms(read.durationMs)} · ${l10n.phoneSelfCheckStepState(read.outcome == 'success'
                            ? 'pass'
                            : read.outcome == null
                            ? 'unknown'
                            : 'fail')}',
                      ),
                    Text('T = ${ms(snapshot.elapsedMs)}; Σ = ${ms(snapshot.sumMs)}; R = ${ms(snapshot.remainderMs)}'),
                    Text(
                      'Σ + R = T: ${l10n.phoneSelfCheckStepState(snapshot.timingConsistent == true
                          ? 'pass'
                          : snapshot.timingConsistent == false
                          ? 'fail'
                          : 'unknown')}',
                    ),
                    Text(
                      't₁, t₂, t₃ > 0: ${l10n.phoneSelfCheckStepState(snapshot.allPositive == true
                          ? 'pass'
                          : snapshot.allPositive == false
                          ? 'fail'
                          : 'unknown')}',
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (snapshot?.active != true)
                        FilledButton(
                          key: const ValueKey('trace-self-check-start'),
                          onPressed: _pending ? null : () => unawaited(_start()),
                          child: Text(l10n.phoneSelfCheckStart),
                        ),
                      if (_handle != null) ...[
                        if (snapshot?.active != false)
                          OutlinedButton(
                            key: const ValueKey('trace-self-check-cancel'),
                            onPressed: _pending ? null : () => unawaited(_cancel()),
                            child: Text(l10n.phoneSelfCheckCancel),
                          ),
                        TextButton(
                          key: const ValueKey('trace-self-check-refresh'),
                          onPressed: _pending ? null : () => unawaited(_read()),
                          child: Text(l10n.phoneSelfCheckRefresh),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
