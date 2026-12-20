import 'dart:convert';

import 'package:dsh_app/ui/plugins/canvas/canvas_protocol.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CanvasFrameGuard', () {
    test('accepts valid ready, pong, resize, invoke, openLink, and error frames', () {
      var now = DateTime(2026, 6, 1, 12, 0, 0);
      final guard = CanvasFrameGuard(nonce: 'n-abc', clock: () => now);

      String frame(int seq, Map<String, Object?> body) => jsonEncode({'nonce': 'n-abc', 'seq': seq, ...body});

      final r1 = guard.parse(frame(1, {'t': 'ready', 'height': 320}));
      expect(r1.isOk, isTrue);
      expect((r1.message as CanvasReady).height, 320);

      final r2 = guard.parse(frame(2, {'t': 'pong', 'id': 7}));
      expect(r2.isOk, isTrue);
      expect((r2.message as CanvasPong).id, 7);

      // Resize clamps to [160, 640]
      final r3 = guard.parse(frame(3, {'t': 'resize', 'height': 9999}));
      expect((r3.message as CanvasResize).height, CanvasLimits.maxSheetHeight);

      final r4 = guard.parse(frame(4, {'t': 'invoke', 'reqId': 'r1', 'actionId': 'save_note', 'payload': {'x': 1}}));
      expect(r4.isOk, isTrue);
      final inv = r4.message as CanvasInvoke;
      expect(inv.reqId, 'r1');
      expect(inv.actionId, 'save_note');
      expect(inv.payload, {'x': 1});

      final r5 = guard.parse(frame(5, {'t': 'openLink', 'url': 'https://example.com/docs'}));
      expect(r5.isOk, isTrue);
      expect((r5.message as CanvasOpenLink).url.host, 'example.com');

      final r6 = guard.parse(frame(6, {'t': 'error', 'message': 'x' * 300}));
      expect(r6.isOk, isTrue);
      expect((r6.message as CanvasErrorReport).message.length, CanvasLimits.maxErrorLength + 1);
    });

    test('rejects oversized frames, bad nonces, and replayed or non-monotonic seq', () {
      final guard = CanvasFrameGuard(nonce: 'secret-1');

      // > 16 KiB frame
      final huge = jsonEncode({'nonce': 'secret-1', 'seq': 1, 't': 'error', 'message': 'a' * (17 * 1024)});
      expect(guard.parse(huge).rejectReason, 'frame-too-large');

      // Wrong nonce does not advance seq
      final badNonce = jsonEncode({'nonce': 'wrong', 'seq': 10, 't': 'ready'});
      expect(guard.parse(badNonce).rejectReason, 'bad-nonce');
      expect(guard.lastSeq, 0);

      // Valid seq 5 succeeds, then replay 5 or older 4 is rejected
      expect(guard.parse(jsonEncode({'nonce': 'secret-1', 'seq': 5, 't': 'ready'})).isOk, isTrue);
      expect(guard.parse(jsonEncode({'nonce': 'secret-1', 'seq': 5, 't': 'ready'})).rejectReason, 'replay-seq');
      expect(guard.parse(jsonEncode({'nonce': 'secret-1', 'seq': 4, 't': 'ready'})).rejectReason, 'replay-seq');
    });

    test('enforces invoke payload size, depth, and sliding-window rate limit', () {
      var now = DateTime(2026, 6, 1, 12, 0, 0);
      final guard = CanvasFrameGuard(nonce: 'n1', clock: () => now);
      var seq = 0;

      // Oversized payload > 4 KiB
      final bigPayload = jsonEncode({
        'nonce': 'n1',
        'seq': ++seq,
        't': 'invoke',
        'reqId': 'r0',
        'actionId': 'act',
        'payload': {'data': 'a' * 5000},
      });
      expect(guard.parse(bigPayload).rejectReason, 'payload-too-large');

      // Deeply nested payload > 8 levels
      Object nested = 'leaf';
      for (var i = 0; i < 12; i++) {
        nested = {'child': nested};
      }
      final deepPayload = jsonEncode({
        'nonce': 'n1',
        'seq': ++seq,
        't': 'invoke',
        'reqId': 'rDeep',
        'actionId': 'act',
        'payload': nested,
      });
      expect(guard.parse(deepPayload).rejectReason, 'payload-too-deep');

      // 4 invokes allowed within 1 s, 5th rate-limited
      for (var i = 0; i < CanvasLimits.maxInvokesPerWindow; i++) {
        final ok = guard.parse(jsonEncode({'nonce': 'n1', 'seq': ++seq, 't': 'invoke', 'reqId': 'r$i', 'actionId': 'go'}));
        expect(ok.isOk, isTrue);
      }
      final limited = guard.parse(jsonEncode({'nonce': 'n1', 'seq': ++seq, 't': 'invoke', 'reqId': 'r4', 'actionId': 'go'}));
      expect(limited.rejectReason, 'rate-limited');

      // Advancing past 1 s window restores allowance
      now = now.add(const Duration(milliseconds: 1100));
      final resumed = guard.parse(jsonEncode({'nonce': 'n1', 'seq': ++seq, 't': 'invoke', 'reqId': 'r5', 'actionId': 'go'}));
      expect(resumed.isOk, isTrue);
    });

    test('blocks non-https, loopback, private-network, and userinfo external links', () {
      expect(parseCanvasExternalLink('https://example.com/a'), isNotNull);
      expect(parseCanvasExternalLink('http://example.com'), isNull);
      expect(parseCanvasExternalLink('javascript:alert(1)'), isNull);
      expect(parseCanvasExternalLink('file:///etc/passwd'), isNull);
      expect(parseCanvasExternalLink('https://127.0.0.1:8080/api'), isNull);
      expect(parseCanvasExternalLink('https://192.168.1.10/admin'), isNull);
      expect(parseCanvasExternalLink('https://localhost/test'), isNull);
      expect(parseCanvasExternalLink('https://user:pass@example.com'), isNull);
    });

    test('projects theme tokens and safely escapes line separators in deliver scripts', () {
      final light = CanvasThemeTokens.fromTheme(ThemeData.light());
      final dark = CanvasThemeTokens.fromTheme(ThemeData.dark());
      expect(light.dark, isFalse);
      expect(dark.dark, isTrue);
      expect(light.tokens.keys, containsAll(['--dsh-bg', '--dsh-ink', '--dsh-primary']));
      expect(light, isNot(dark));

      final script = canvasDeliverScript('state.patch', {'text': 'a\u2028b\u2029c'});
      expect(script, contains('window.__dshGoCanvas'));
      expect(script, isNot(contains('\u2028')));
      expect(script, isNot(contains('\u2029')));
    });
  });
}
