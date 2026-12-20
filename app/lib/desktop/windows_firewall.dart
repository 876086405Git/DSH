// Windows Firewall elevation bridge (docs/design/desktop.md, "Windows 防火墙"):
// asks the Windows runner (`dsh/windows` -> ShellExecuteExW("runas")) to add a
// Private-network inbound allow rule for the host's `node.exe`, replacing any
// prior block or stale-path rules. Never prompts automatically; callers invoke
// [allowHost] only after explicit user consent.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Outcome of a Windows Firewall elevation request.
enum WindowsFirewallOutcome {
  /// UAC succeeded and the Private-network inbound allow rule is in place.
  allowed,

  /// The user dismissed or declined the UAC prompt (`ERROR_CANCELLED`).
  cancelled,

  /// No known host program, not on Windows, or the native channel is absent.
  unavailable,

  /// Elevation or `netsh` failed (see [WindowsFirewallResult.code]).
  failed,
}

@immutable
class WindowsFirewallResult {
  const WindowsFirewallResult({required this.outcome, this.code, this.message});

  const WindowsFirewallResult.allowed() : this(outcome: WindowsFirewallOutcome.allowed, code: 'allowed');

  const WindowsFirewallResult.cancelled() : this(outcome: WindowsFirewallOutcome.cancelled, code: 'cancelled');

  const WindowsFirewallResult.unavailable() : this(outcome: WindowsFirewallOutcome.unavailable, code: 'unavailable');

  final WindowsFirewallOutcome outcome;

  /// Stable machine-readable code (`allowed`, `cancelled`, `unavailable`,
  /// `invalid_program`, `not_found`, `busy`, `elevation_failed`, `timeout`, `failed`).
  final String? code;
  final String? message;

  bool get isAllowed => outcome == WindowsFirewallOutcome.allowed;
  bool get isCancelled => outcome == WindowsFirewallOutcome.cancelled;

  @override
  bool operator ==(Object other) =>
      other is WindowsFirewallResult && other.outcome == outcome && other.code == code && other.message == message;

  @override
  int get hashCode => Object.hash(outcome, code, message);

  @override
  String toString() => 'WindowsFirewallResult(${outcome.name}, code: $code${message == null ? '' : ', message: $message'})';
}

/// Dart client for the Windows runner's `dsh/windows` firewall elevation method.
class WindowsFirewallChannel {
  const WindowsFirewallChannel({MethodChannel? channel, this.isWindows})
    : _channel = channel ?? const MethodChannel('dsh/windows');

  final MethodChannel _channel;
  final bool? isWindows;

  /// Runs UAC elevation to allow [program] (defaults to `<exe dir>\data\node\node.exe`
  /// on the native side) on Windows Private networks.
  Future<WindowsFirewallResult> allowHost({String? program}) async {
    if (!(isWindows ?? Platform.isWindows)) {
      return const WindowsFirewallResult.unavailable();
    }
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'allowFirewall',
        program != null && program.isNotEmpty ? {'program': program} : const <String, Object?>{},
      );
      return switch (raw?['status']) {
        'allowed' => const WindowsFirewallResult.allowed(),
        'cancelled' => const WindowsFirewallResult.cancelled(),
        final status => WindowsFirewallResult(
          outcome: WindowsFirewallOutcome.failed,
          code: status is String ? status : 'failed',
          message: raw?['message'] is String ? raw!['message']! as String : 'unexpected firewall response',
        ),
      };
    } on MissingPluginException {
      return const WindowsFirewallResult.unavailable();
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return const WindowsFirewallResult.cancelled();
      return WindowsFirewallResult(
        outcome: WindowsFirewallOutcome.failed,
        code: error.code.isEmpty ? 'failed' : error.code,
        message: error.message,
      );
    }
  }
}

final windowsFirewallProvider = Provider<WindowsFirewallChannel>((ref) => const WindowsFirewallChannel());
