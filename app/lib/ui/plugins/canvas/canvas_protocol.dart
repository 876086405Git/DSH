// Controlled postMessage RPC protocol for offline local-sandbox plugin canvases:
// bounded frame parsing (16 KiB), nonce + strictly monotonic seq anti-replay,
// invoke rate limiting, https public-host link filtering, and --dsh-* theme tokens.

import 'dart:convert';
import 'dart:math';

import 'package:dsh_client/dsh_client.dart' show dshGoCanvasFileMaxBytes, dshGoCanvasTotalMaxBytes;
import 'package:flutter/foundation.dart' show immutable, mapEquals, visibleForTesting;
import 'package:flutter/material.dart';

import '../../chat/dsh_ui/dsh_ui_app_document.dart' show dshAppPublicHost;
import '../../theme/theme.dart';
import '../islands/island_theme.dart' show cssColor;

/// JavaScriptChannel name registered on the canvas WebView.
const canvasJsChannel = 'DshGoCanvas';

/// Hard runtime budgets enforced by the App regardless of bridge or plugin input.
abstract final class CanvasLimits {
  static const maxFrameBytes = 16 * 1024;
  static const maxPayloadBytes = 4 * 1024;
  static const maxPayloadDepth = 8;
  static const maxErrorLength = 200;
  static const maxFiles = 50;
  static const maxFileBytes = dshGoCanvasFileMaxBytes;
  static const maxTotalBytes = dshGoCanvasTotalMaxBytes;
  static const minSheetHeight = 160.0;
  static const maxSheetHeight = 640.0;
  static const invokeWindow = Duration(seconds: 1);
  static const maxInvokesPerWindow = 4;
  static const gestureWindow = Duration(milliseconds: 1500);
}

final _actionIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.:-]{0,63}$');

/// Optional deterministic RPC nonce generator for widget tests (where HttpClient is mocked).
@visibleForTesting
String Function()? debugCanvasRpcNonce;

/// Returns a fresh per-launch RPC nonce (or [debugCanvasRpcNonce] in tests).
String nextCanvasRpcNonce() => debugCanvasRpcNonce?.call() ?? generateCanvasSecret(16);

/// Generates a cryptographically random URL-safe token of [bytes] random bytes.
String generateCanvasSecret([int bytes = 24]) {
  final random = Random.secure();
  return base64Url.encode(List<int>.generate(bytes, (_) => random.nextInt(256))).replaceAll('=', '');
}

/// Constant-time comparison for bearer tokens and RPC nonces.
bool canvasConstantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  var diff = ab.length ^ bb.length;
  final len = min(ab.length, bb.length);
  for (var i = 0; i < len; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff == 0;
}

/// Validated upward message sent from a canvas page to the App.
@immutable
sealed class CanvasInbound {
  const CanvasInbound();
}

final class CanvasReady extends CanvasInbound {
  const CanvasReady({this.height});

  final double? height;
}

final class CanvasPong extends CanvasInbound {
  const CanvasPong({required this.id});

  final int id;
}

final class CanvasResize extends CanvasInbound {
  const CanvasResize({required this.height});

  final double height;
}

final class CanvasInvoke extends CanvasInbound {
  const CanvasInvoke({required this.reqId, required this.actionId, this.payload});

  final String reqId;
  final String actionId;
  final Object? payload;
}

final class CanvasOpenLink extends CanvasInbound {
  const CanvasOpenLink({required this.url});

  final Uri url;
}

final class CanvasErrorReport extends CanvasInbound {
  const CanvasErrorReport({required this.message});

  final String message;
}

/// Result of parsing and validating one raw postMessage frame.
@immutable
class CanvasParseResult {
  const CanvasParseResult.ok(this.message) : rejectReason = null, rejectedReqId = null;

  const CanvasParseResult.reject(this.rejectReason, {this.rejectedReqId}) : message = null;

  final CanvasInbound? message;
  final String? rejectReason;

  /// For an authenticated `invoke` frame rejected after `nonce`/`seq` checks
  /// (e.g. `rate-limited`, `invalid-action-id`, `payload-too-large`), carries
  /// its `reqId` so the host can reject the waiting JS Promise cleanly.
  final String? rejectedReqId;

  bool get isOk => message != null;
}

/// Stateful per-launch guard enforcing frame size, nonce, monotonic seq, and rate limits.
class CanvasFrameGuard {
  CanvasFrameGuard({required this.nonce, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final String nonce;
  final DateTime Function() _clock;
  int _lastSeq = 0;
  final List<DateTime> _invokeTimes = [];

  int get lastSeq => _lastSeq;

  /// Parses [raw] from [canvasJsChannel], verifying size, nonce, seq, schema, and rate limits.
  CanvasParseResult parse(String raw) {
    if (utf8.encode(raw).length > CanvasLimits.maxFrameBytes) {
      return const CanvasParseResult.reject('frame-too-large');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const CanvasParseResult.reject('invalid-json');
    }
    if (decoded is! Map) return const CanvasParseResult.reject('not-object');
    final frameNonce = decoded['nonce'];
    if (frameNonce is! String || !canvasConstantTimeEquals(frameNonce, nonce)) {
      return const CanvasParseResult.reject('bad-nonce');
    }
    final seq = decoded['seq'];
    if (seq is! int || seq <= _lastSeq) {
      return const CanvasParseResult.reject('replay-seq');
    }
    final type = decoded['t'] ?? decoded['type'];
    if (type is! String || type.isEmpty) {
      return const CanvasParseResult.reject('missing-type');
    }
    // Commit sequence only after authentication and monotonic checks succeed.
    _lastSeq = seq;

    switch (type) {
      case 'ready':
        final rawHeight = decoded['height'];
        final double? height;
        if (rawHeight == null) {
          height = null;
        } else if (rawHeight is num && rawHeight.isFinite && rawHeight > 0) {
          height = rawHeight.toDouble().clamp(CanvasLimits.minSheetHeight, CanvasLimits.maxSheetHeight);
        } else {
          return const CanvasParseResult.reject('invalid-height');
        }
        return CanvasParseResult.ok(CanvasReady(height: height));

      case 'pong':
      case 'heartbeat':
        final rawId = decoded['id'] ?? decoded['pingId'] ?? 0;
        if (rawId is! int || rawId < 0) return const CanvasParseResult.reject('invalid-pong');
        return CanvasParseResult.ok(CanvasPong(id: rawId));

      case 'resize':
        final rawHeight = decoded['height'];
        if (rawHeight is! num || !rawHeight.isFinite || rawHeight <= 0) {
          return const CanvasParseResult.reject('invalid-height');
        }
        final clamped = rawHeight.toDouble().clamp(CanvasLimits.minSheetHeight, CanvasLimits.maxSheetHeight);
        return CanvasParseResult.ok(CanvasResize(height: clamped));

      case 'invoke':
        final reqId = decoded['reqId'];
        final actionId = decoded['actionId'];
        if (reqId is! String || reqId.isEmpty || reqId.length > 64) {
          return const CanvasParseResult.reject('invalid-req-id');
        }
        if (actionId is! String || !_actionIdPattern.hasMatch(actionId)) {
          return CanvasParseResult.reject('invalid-action-id', rejectedReqId: reqId);
        }
        final payload = decoded['payload'];
        if (payload != null) {
          if (!_withinDepth(payload, CanvasLimits.maxPayloadDepth)) {
            return CanvasParseResult.reject('payload-too-deep', rejectedReqId: reqId);
          }
          if (utf8.encode(jsonEncode(payload)).length > CanvasLimits.maxPayloadBytes) {
            return CanvasParseResult.reject('payload-too-large', rejectedReqId: reqId);
          }
        }
        if (!_allowInvoke()) {
          return CanvasParseResult.reject('rate-limited', rejectedReqId: reqId);
        }
        return CanvasParseResult.ok(CanvasInvoke(reqId: reqId, actionId: actionId, payload: payload));

      case 'openLink':
      case 'link':
        final rawUrl = decoded['url'];
        if (rawUrl is! String || rawUrl.isEmpty || rawUrl.length > 2048) {
          return const CanvasParseResult.reject('invalid-link');
        }
        final uri = parseCanvasExternalLink(rawUrl);
        if (uri == null) return const CanvasParseResult.reject('blocked-link');
        return CanvasParseResult.ok(CanvasOpenLink(url: uri));

      case 'error':
        final rawMessage = decoded['message'];
        if (rawMessage is! String) return const CanvasParseResult.reject('invalid-error');
        final trimmed = rawMessage.trim();
        final capped = trimmed.length <= CanvasLimits.maxErrorLength
            ? trimmed
            : '${trimmed.substring(0, CanvasLimits.maxErrorLength)}…';
        return CanvasParseResult.ok(CanvasErrorReport(message: capped));

      default:
        return const CanvasParseResult.reject('unknown-type');
    }
  }

  bool _allowInvoke() {
    final now = _clock();
    final cutoff = now.subtract(CanvasLimits.invokeWindow);
    _invokeTimes.removeWhere((t) => !t.isAfter(cutoff));
    if (_invokeTimes.length >= CanvasLimits.maxInvokesPerWindow) return false;
    _invokeTimes.add(now);
    return true;
  }

  static bool _withinDepth(Object? value, int remaining) {
    if (remaining < 0) return false;
    if (value is List) {
      for (final item in value) {
        if (!_withinDepth(item, remaining - 1)) return false;
      }
    } else if (value is Map) {
      for (final entry in value.entries) {
        if (entry.key is! String || !_withinDepth(entry.value, remaining - 1)) return false;
      }
    }
    return true;
  }
}

/// Validates an external link requested by a canvas: public `https://` hosts only,
/// no userinfo, no loopback/private/LAN addresses.
Uri? parseCanvasExternalLink(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) return null;
  if (!dshAppPublicHost(uri.host)) return null;
  return uri;
}

/// App theme projected to `--dsh-*` CSS custom properties for offline canvases.
@immutable
class CanvasThemeTokens {
  const CanvasThemeTokens({required this.dark, required this.tokens, this.textScale = 1});

  factory CanvasThemeTokens.fromTheme(ThemeData theme, {double textScale = 1}) {
    final scheme = theme.colorScheme;
    final colors = theme.extension<DshColors>();
    final dark = theme.brightness == Brightness.dark;
    final ink = scheme.onSurface;
    final tertiary = colors?.textTertiary ?? scheme.onSurfaceVariant;
    return CanvasThemeTokens(
      dark: dark,
      textScale: textScale,
      tokens: Map.unmodifiable({
        '--dsh-bg': cssColor(scheme.surface),
        '--dsh-surface': cssColor(scheme.surface),
        '--dsh-surface-low': cssColor(scheme.surfaceContainerLow),
        '--dsh-surface-card': cssColor(scheme.surfaceContainer),
        '--dsh-surface-high': cssColor(scheme.surfaceContainerHigh),
        '--dsh-ink': cssColor(ink),
        '--dsh-ink-secondary': cssColor(scheme.onSurfaceVariant),
        '--dsh-ink-tertiary': cssColor(tertiary),
        '--dsh-border': cssColor(scheme.outlineVariant),
        '--dsh-border-strong': cssColor(scheme.outline),
        '--dsh-primary': cssColor(scheme.primary),
        '--dsh-on-primary': cssColor(scheme.onPrimary),
        '--dsh-primary-container': cssColor(scheme.primaryContainer),
        '--dsh-on-primary-container': cssColor(scheme.onPrimaryContainer),
        '--dsh-success': cssColor(colors?.success ?? scheme.tertiary),
        '--dsh-warning': cssColor(colors?.warning ?? scheme.tertiary),
        '--dsh-danger': cssColor(colors?.danger ?? scheme.error),
        '--dsh-info': cssColor(colors?.info ?? scheme.primary),
        '--dsh-code-bg': cssColor(colors?.codeWellBg ?? scheme.surfaceContainerHighest),
        '--dsh-code-fg': cssColor(colors?.codeWellFg ?? ink),
      }),
    );
  }

  final bool dark;
  final Map<String, String> tokens;
  final double textScale;

  int get textZoom => (textScale * 100).round().clamp(50, 300);

  Map<String, Object?> toJson() => {'dark': dark, 'textScale': textScale, 'tokens': tokens};

  @override
  bool operator ==(Object other) =>
      other is CanvasThemeTokens && other.dark == dark && other.textScale == textScale && mapEquals(other.tokens, tokens);

  @override
  int get hashCode =>
      Object.hash(dark, textScale, Object.hashAllUnordered(tokens.entries.map((e) => Object.hash(e.key, e.value))));
}

/// Builds a JS statement delivering one App -> Canvas message to the boot stub.
String canvasDeliverScript(String type, Object? payload) {
  final encoded = jsonEncode({'t': type, 'p': payload})
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
  return 'window.__dshGoCanvas&&window.__dshGoCanvas._deliver($encoded);';
}
