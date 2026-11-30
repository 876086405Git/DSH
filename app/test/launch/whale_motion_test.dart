// The whale launch's timeline and motion (lib/launch/whale_motion.dart): what it starts from and
// lands on, in the system icon's own place; the frames are in launch_golden_test.dart.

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
      WhaleMotion.curl,
      WhaleMotion.flat,
      WhaleMotion.become,
      WhaleMotion.bead,
      WhaleMotion.waterNarrow,
      WhaleMotion.settle,
      WhaleMotion.lineOut,
      WhaleMotion.sweep,
    ];
    for (final (a, b) in spans) {
      expect(a, lessThan(b));
      expect(b, lessThanOrEqualTo(m.inMilliseconds));
    }
    // The last letter is up before the end.
    expect(WhaleMotion.letters + 4 * WhaleMotion.letterGap + 460, lessThan(m.inMilliseconds));
    // It plops in, then breaks out, blows at the top, lands, and the bead comes to rest after.
    expect(WhaleMotion.plop, lessThan(WhaleMotion.breach));
    expect(WhaleMotion.breach, lessThan(WhaleMotion.spout));
    expect(WhaleMotion.spout, lessThan(WhaleMotion.land));
    expect(WhaleMotion.land, lessThan(WhaleMotion.bead.$2));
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
    final landed = WhaleMotion.pose(WhaleMotion.land);
    expect(landed.curl, 1);
    expect(landed.angle, closeTo(WhaleMotion.curlAngle, 1e-9));
    expect(landed.scale, closeTo(WhaleMotion.curlScale, 1e-9));
    final mark = WhaleMotion.markAt + const Offset(2, -4) + WhaleMotion.curlOffset;
    expect((landed.at - mark).distance, lessThan(0.01));
    // At the top it is well clear of the water.
    final top = WhaleMotion.pose(WhaleMotion.spout);
    expect(top.at.dy, lessThan(WhaleMotion.cy - WhaleMotion.icon));
  });

  test('the bead leaves the blowhole and lands on the mark\'s bubble', () {
    final blowhole = WhaleMotion.pose(WhaleMotion.bead.$1).blowhole();
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$1) - blowhole.at).distance, lessThan(1e-6));
    expect((WhaleMotion.beadAt(WhaleMotion.bead.$2) - WhaleMotion.ballAt).distance, lessThan(1e-6));
    // A thrown arc: halfway, above the straight line between the two.
    final mid = WhaleMotion.beadAt((WhaleMotion.bead.$1 + WhaleMotion.bead.$2) / 2);
    expect(mid.dy, lessThan((blowhole.at.dy + WhaleMotion.ballAt.dy) / 2));
  });

  test('the water spreads under the icon, then closes into the wordmark\'s line', () {
    expect(WhaleMotion.waterAt(0).grow, 0);
    final open = WhaleMotion.waterAt(WhaleMotion.water.$2);
    expect(open.half, closeTo(1.32 * WhaleMotion.icon, 1e-9));
    final closed = WhaleMotion.waterAt(WhaleMotion.waterNarrow.$2);
    expect(closed.half, closeTo(52, 1e-9));
    expect(closed.amp, 0);
    // Flat once it has closed.
    expect(WhaleMotion.surfaceY(100, 3000, closed.amp, 500), closeTo(500, 1e-9));
  });

  test('the surface lifts where the whale breaks through', () {
    const x = WhaleMotion.cx - 0.82 * WhaleMotion.icon;
    final calm = WhaleMotion.surfaceY(x, WhaleMotion.breach - 600, 0);
    final lifted = WhaleMotion.surfaceY(x, WhaleMotion.breach + 30, 0);
    expect(calm, closeTo(WhaleMotion.waterY, 0.01));
    expect(lifted, lessThan(WhaleMotion.waterY - 7));
  });

  test('the same splash on every launch', () {
    expect(WhaleMotion.plopDrops, hasLength(8));
    expect(WhaleMotion.breachDrops, hasLength(11));
    expect(WhaleMotion.mist, hasLength(9));
    // Thrown upward, every one.
    for (final d in [...WhaleMotion.plopDrops, ...WhaleMotion.breachDrops]) {
      expect(d.vy, lessThan(0));
    }
    // Park–Miller from seed 3: the first drop is always this one.
    expect(WhaleMotion.plopDrops.first.radius, closeTo(1.1 + 1.9 * _parkMiller(3, 3), 1e-12));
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
