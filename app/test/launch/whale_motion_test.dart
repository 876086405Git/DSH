// The whale launch's timeline and motion (lib/launch/whale_motion.dart): what it starts from and
// lands on, in the system icon's own place; the frames are in launch_golden_test.dart.

import 'dart:ui';

import 'package:dsh_app/launch/whale_motion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const m = WhaleMotion.total;

  test('every part of the story ends by the total', () {
    final spans = [
      WhaleMotion.plate,
      WhaleMotion.gather,
      WhaleMotion.hop,
      WhaleMotion.water,
      WhaleMotion.under,
      WhaleMotion.wet,
      WhaleMotion.tuck,
      WhaleMotion.dorsalHide,
      WhaleMotion.flukeUnder,
      WhaleMotion.detailFade,
      WhaleMotion.curl,
      WhaleMotion.morph,
      WhaleMotion.morphCentre,
      WhaleMotion.become,
      WhaleMotion.bead,
      WhaleMotion.beadClear,
      WhaleMotion.waterNarrow,
      WhaleMotion.waterFade,
      WhaleMotion.settle,
      WhaleMotion.lineOut,
      WhaleMotion.sweep,
      WhaleMotion.sheen,
    ];
    for (final (a, b) in spans) {
      expect(a, lessThan(b));
      expect(b, lessThanOrEqualTo(m.inMilliseconds));
    }
    // The last letter is up before the end.
    expect(WhaleMotion.letters + 5 * WhaleMotion.letterGap + 460, lessThan(m.inMilliseconds));
    // It plops in, then breaks out, blows at the top, lands, and the bead comes to rest after.
    expect(WhaleMotion.plop, lessThan(WhaleMotion.breach));
    expect(WhaleMotion.breach, lessThan(WhaleMotion.spout));
    expect(WhaleMotion.spout, lessThan(WhaleMotion.land));
    expect(WhaleMotion.land, lessThan(WhaleMotion.bead.$2));
    // The flipper is folded away before the outline starts to turn, and the turn ends as it lands.
    expect(WhaleMotion.tuck.$2, lessThanOrEqualTo(WhaleMotion.morph.$1));
    expect(WhaleMotion.morph.$2, WhaleMotion.land);
    expect(WhaleMotion.morphCentre.$2, WhaleMotion.land);
    // The body of water is gone just before its line lifts with the lockup.
    expect(WhaleMotion.waterFade.$2, lessThanOrEqualTo(WhaleMotion.settle.$1 + 40));
  });

  test('a straight spine leaves the body as drawn', () {
    final spine = Spine(0, 0, 0);
    for (final (x, y) in [(150.0, 6.0), (-4.0, 3.0), (70.0, -30.0)]) {
      final p = spine.map(x, y);
      expect(p.dx, closeTo(x, 1e-6));
      expect(p.dy, closeTo(y, 1e-6));
    }
    expect(spine.angle(120), 0);
  });

  test('the leap: out of the water on the left, curled into the mark\'s pose where the mark is', () {
    final out = WhaleMotion.pose(WhaleMotion.breach - 60);
    expect(out.u, 0);
    expect(out.at, WhaleMotion.leapStart);
    expect(out.at.dy, greaterThan(WhaleMotion.waterY));
    expect(out.curl, 0);
    expect(out.tuck, 0);
    final landed = WhaleMotion.pose(WhaleMotion.land);
    expect(landed.curl, 1);
    expect(landed.tuck, 1);
    expect(landed.angle, closeTo(WhaleMotion.curlAngle, 1e-9));
    expect(landed.scale, closeTo(WhaleMotion.curlScale, 1e-9));
    final mark = WhaleMotion.markAt + const Offset(2, -4) + WhaleMotion.curlOffset;
    expect((landed.at - mark).distance, lessThan(0.01));
    // Quick off the water, gliding in: its last 20 ms cover a fraction of its first.
    final first = WhaleMotion.pose(WhaleMotion.breach - 40).at - out.at;
    final last = landed.at - WhaleMotion.pose(WhaleMotion.land - 20).at;
    expect(last.distance, lessThan(first.distance / 10));
    // At the top it is well clear of the water.
    final top = WhaleMotion.pose(WhaleMotion.spout);
    expect(top.at.dy, lessThan(WhaleMotion.cy - WhaleMotion.icon));
    expect(WhaleMotion.spoutAt.at, top.blowhole().at);
  });

  test('the bead leaves the blowhole and lands on the mark\'s bubble', () {
    final blowhole = WhaleMotion.pose(WhaleMotion.bead.$1).blowhole();
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$1) - blowhole.at).distance, lessThan(1e-6));
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$2) - WhaleMotion.ballAt).distance, lessThan(1e-6));
    // A thrown arc: halfway, above the straight line between the two; coming down at the end.
    final mid = WhaleMotion.beadAt((WhaleMotion.bead.$1 + WhaleMotion.bead.$2) / 2);
    expect(mid.dy, lessThan((blowhole.at.dy + WhaleMotion.ballAt.dy) / 2));
    expect(WhaleMotion.beadVelocity(WhaleMotion.bead.$2).dy, greaterThan(0));
  });

  test('the mark settles, and only moves under the bead once it has landed', () {
    expect(WhaleMotion.landScale(WhaleMotion.rest), 1);
    expect(WhaleMotion.landScale(WhaleMotion.total.inMilliseconds.toDouble()), closeTo(1, 1e-4));
    for (final f in [WhaleMotion.impact, WhaleMotion.catchTilt, WhaleMotion.flick]) {
      expect(f(WhaleMotion.bead.$2), 0);
      expect(f(WhaleMotion.bead.$2 + 100), isNot(0));
      expect(f(WhaleMotion.total.inMilliseconds.toDouble()).abs(), lessThan(1e-4));
    }
    expect(WhaleMotion.seal(WhaleMotion.become.$1), 0);
    expect(WhaleMotion.seal((WhaleMotion.become.$1 + WhaleMotion.become.$2) / 2), closeTo(1, 1e-9));
    expect(WhaleMotion.seal(WhaleMotion.become.$2), 0);
  });

  test('the morph: both outlines sampled to the same points, the mark\'s on the mark', () {
    expect(WhaleMotion.whaleLoop, hasLength(164));
    expect(WhaleMotion.glyphLoop, hasLength(164));
    expect(WhaleMotion.finFrom, 126);
    expect(WhaleMotion.whaleBelly, hasLength(WhaleMotion.glyphBelly.length));
    // From the tail's notch, round the outline.
    expect((WhaleMotion.glyphLoop.first - WhaleMotion.grid(41.533, 42.237)).distance, lessThan(1e-9));
    expect(WhaleMotion.whaleLoop.first, (true, const Offset(-14, 1)));
    // Inside the mark's box, and evenly spread: no two points piled up.
    final box = Rect.fromPoints(WhaleMotion.grid(26.7, 28), WhaleMotion.grid(81.3, 80.1));
    for (var i = 0; i < WhaleMotion.glyphLoop.length; i++) {
      final p = WhaleMotion.glyphLoop[i];
      expect(box.contains(p), isTrue);
      expect((p - WhaleMotion.glyphLoop[(i + 1) % 164]).distance, greaterThan(0.2));
    }
  });

  test('the water spreads under the icon, then closes into the wordmark\'s line', () {
    expect(WhaleMotion.waterAt(0).grow, 0);
    final open = WhaleMotion.waterAt(WhaleMotion.water.$2);
    expect(open.half, closeTo(1.32 * WhaleMotion.icon, 1e-9));
    expect(open.fill, 1);
    final closed = WhaleMotion.waterAt(WhaleMotion.waterNarrow.$2);
    expect(closed.half, closeTo(54, 1e-9));
    expect(closed.amp, 0);
    expect(closed.fill, 0);
    // Flat once it has closed.
    expect(WhaleMotion.surfaceY(100, 3000, closed.amp, 500), closeTo(500, 1e-9));
  });

  test('the surface line rises from the water to sit under the wordmark, and goes', () {
    final water = WhaleMotion.waterline(2000, WhaleMotion.waterAt(2000));
    expect(water.y, WhaleMotion.waterY);
    expect(water.alpha, 1);
    final t = WhaleMotion.settle.$2;
    final lifted = WhaleMotion.waterline(t, WhaleMotion.waterAt(t));
    // The wordmark's baseline (and 5 below), in the lockup risen and scaled to 0.8.
    const y = WhaleMotion.cy - WhaleMotion.rise + (WhaleMotion.baseline + 5 - WhaleMotion.cy) * WhaleMotion.lockScale;
    expect(lifted.y, closeTo(y, 1e-9));
    expect(lifted.half, closeTo(54 * WhaleMotion.lockScale, 1e-9));
    final gone = WhaleMotion.lineOut.$2;
    expect(WhaleMotion.waterline(gone, WhaleMotion.waterAt(gone)).alpha, 0);
  });

  test('the surface lifts where the whale breaks through, and only the water does', () {
    const x = WhaleMotion.leapX + 6;
    final calm = WhaleMotion.surfaceY(x, WhaleMotion.breach - 600, 0);
    final lifted = WhaleMotion.surfaceY(x, WhaleMotion.breach + 25, 0);
    expect(calm, closeTo(WhaleMotion.waterY, 0.01));
    expect(lifted, closeTo(WhaleMotion.waterY - 9.5, 1e-9));
    expect(WhaleMotion.surfaceY(x, WhaleMotion.breach + 25, 0, 300), 300);
  });

  test('the shadow under the water dives and turns up toward the breach', () {
    final start = WhaleMotion.shadowAt(WhaleMotion.under.$1);
    final end = WhaleMotion.shadowAt(WhaleMotion.under.$2);
    expect(start.at, WhaleMotion.underPath.first);
    expect(end.at, WhaleMotion.underPath.last);
    // Heading down and left, then up and left.
    expect(start.angle, inExclusiveRange(1.5708, 3.1416));
    expect(end.angle, inExclusiveRange(-3.1416, -1.5708));
  });

  test('the same splash on every launch', () {
    expect(WhaleMotion.plopDrops, hasLength(12));
    expect(WhaleMotion.breachDrops, hasLength(16));
    expect(WhaleMotion.shedDrops, hasLength(14));
    expect(WhaleMotion.underBubbles, hasLength(11));
    expect(WhaleMotion.mist, hasLength(13));
    expect(WhaleMotion.spray, hasLength(10));
    // Thrown upward, every one.
    for (final d in [...WhaleMotion.plopDrops, ...WhaleMotion.breachDrops]) {
      expect(d.vy, lessThan(0));
    }
    // Shed in order, from the whale as it breaks out.
    for (var i = 1; i < WhaleMotion.shedDrops.length; i++) {
      expect(WhaleMotion.shedDrops[i].at, greaterThan(WhaleMotion.shedDrops[i - 1].at));
    }
    // Park–Miller from seed 3: the first drop is always this one.
    expect(WhaleMotion.plopDrops.first.radius, closeTo(1.0 + 2.0 * _parkMiller(3, 3), 1e-12));
    // The first puff of the blow goes straight up the middle; the rest alternate sides.
    expect(WhaleMotion.mist[1].angle, lessThan(0));
    expect(WhaleMotion.mist[2].angle, greaterThan(0));
  });
}

/// The [n]th value (1-based) of the Park–Miller sequence from [seed].
double _parkMiller(int seed, int n) {
  var s = seed;
  for (var i = 0; i < n; i++) {
    s = (s * 16807) % 2147483647;
  }
  return (s - 1) / 2147483646;
}
