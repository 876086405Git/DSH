// 触感语法: every haptic in the app is a few beats, and the beats say what
// happened. Three things carry it:
//
//   strength   how much it matters
//              texture (a reply coming in, a tool at work,
//              a slider's steps)                           .2–.45
//              touch (a tap, a selection, a switch)         .4–.65
//              change (a long press, a mode, the launch)    .6–.8
//              outcome (done, waiting on you, failed)       .7–1
//   sharpness  what kind of thing it is: crisp for the machine's own (code, tools,
//              switches, the work mode), round for the living and warm (a reply's
//              words, 伙伴小屋, the tavern's wood)
//   rhythm     what it means
//              one beat                    acknowledged
//              weak → strong               landed: done
//              two even knocks             waiting for your OK
//              two knocks, the second up   a question for you
//              three falling               it failed
//              a swell, then a beat        arriving (the launch, a mode)
//
// The sounds keep the same beats (tool/make_feel_sounds.py), so what you hear
// and what you feel land together. The faint, quick ones ([Haptic.isFine]) play
// only on a linear motor: on a rotor they blur into a buzz, so there the hand
// gets the touches and outcomes alone. Android plays the beats as composition
// primitives or a waveform (feel/FeelPlugin.kt), iOS as a Core Haptics pattern
// (Runner/FeelChannel.swift); without either, each beat is the nearest of
// Flutter's own HapticFeedback.

import 'package:flutter/foundation.dart';

/// One beat of a haptic.
@immutable
class Beat {
  /// A tap at [at] ms.
  const Beat(this.at, this.intensity, this.sharpness) : swell = 0;

  /// A swell from [at] that builds over [swell] ms to [intensity]: the wind-up before a beat.
  const Beat.swell(this.at, this.swell, this.intensity, this.sharpness);

  /// From the start of the haptic, ms.
  final int at;

  /// 0–1.
  final double intensity;

  /// 0 round and low … 1 crisp and high.
  final double sharpness;

  /// The length of a swell, ms; 0 for a tap.
  final int swell;

  /// As `dsh/feel` takes it.
  List<num> get wire => [at, intensity, sharpness, swell];
}

/// What a haptic means; [beats] are how it feels.
enum Haptic {
  // ── Touch ──

  /// A selection moved: a tab, a segment, a picker step, a drag across items.
  tick([Beat(0, .40, .80)]),

  /// A light press: a button, a chip, a row's action.
  tap([Beat(0, .55, .60)]),

  /// A firmer one: a long press opening a menu, a drag picking something up.
  press([Beat(0, .75, .45)]),

  /// The heaviest: a hold that went through, something deleted.
  thud([Beat(0, .95, .20)]),

  /// A slider passing one of its steps, a picker's notch: the faintest crisp click, one per step
  /// under the finger (a linear motor only: a rotor's would blur into a buzz).
  detent([Beat(0, .30, .95)]),

  /// A drag crossed the line where letting go acts (pull to refresh, swipe to act, drag to close),
  /// or back over it: one firm click, so the hand knows before it lets go.
  threshold([Beat(0, .60, .70)]),

  /// A switch on: bright. Off: duller and lighter, so the direction is felt too.
  on([Beat(0, .62, .85)]),
  off([Beat(0, .45, .25)]),

  /// A message leaving: a small lift, then the click.
  send([Beat.swell(0, 40, .30, .50), Beat(45, .62, .70)]),

  // ── A reply coming in (under 回复输出时轻震) ──

  /// Words: the faintest round tick.
  stream([Beat(0, .26, .35)]),

  /// A new paragraph, list item or heading: a little firmer, so the shape of the answer is felt.
  streamBreak([Beat(0, .42, .50)]),

  /// Inside a code block: fainter and crisp, like keys.
  streamCode([Beat(0, .22, .90)]),

  /// A tool starts: one crisp click.
  toolStart([Beat(0, .45, .85)]),

  /// A tool came back: a small crisp double.
  toolDone([Beat(0, .30, .70), Beat(55, .42, .80)]),

  /// A tool failed: one dull beat.
  toolFail([Beat(0, .55, .25)]),

  // ── Outcomes ──

  /// A short turn ended while watched: barely there, just "that's all".
  settle([Beat(0, .35, .30)]),

  /// A turn worth waiting for finished: weak, then strong — landed.
  success([Beat(0, .45, .40), Beat(110, .85, .55)]),

  /// Something waits for your OK: two even knocks.
  approval([Beat(0, .70, .60), Beat(150, .70, .60)]),

  /// A question for you: two knocks, the second lifting like a voice does.
  question([Beat(0, .52, .35), Beat(150, .64, .80)]),

  /// It failed: three falling.
  error([Beat(0, 1, .35), Beat(85, .75, .30), Beat(170, .50, .25)]),

  /// Stopped: one soft low beat.
  stopped([Beat(0, .50, .15)]),

  // ── Arrivals: a swell over the visual wind-up, then the beat as it goes ──

  /// The launch screen's whale (lib/launch/whale_motion.dart): the icon drops into the water, the
  /// whale breaks out of it, it lands as the mark, the bead settles against it. Every gap under a
  /// second: Android's compositions take no longer pause between primitives.
  launch([
    Beat(430, .32, .30),
    Beat.swell(760, 240, .20, .25),
    Beat(1000, .50, .35),
    Beat.swell(1620, 290, .22, .20),
    Beat(1930, .62, .30),
    Beat(2250, .30, .85),
  ]),

  /// Back to 工作: crisp, like the tools it holds.
  modeWork([Beat.swell(0, 420, .25, .60), Beat(480, .78, .85)]),

  /// Into 伙伴小屋: a heartbeat, lub — dub.
  modeCompanion([Beat.swell(0, 420, .22, .15), Beat(480, .65, .20), Beat(630, .42, .15)]),

  /// Into the tavern: a mug set down on wood, and its small rattle.
  modeTavern([Beat.swell(0, 420, .28, .30), Beat(480, .92, .10), Beat(570, .32, .45), Beat(650, .18, .45)]),

  // ── The microphone ──

  /// Opens: two quick taps up. Closes: down.
  micOn([Beat(0, .40, .70), Beat(65, .55, .90)]),
  micOff([Beat(0, .55, .90), Beat(65, .40, .70)]);

  const Haptic(this.beats);
  final List<Beat> beats;

  /// The texture a reply makes as it comes in: off with 回复输出时轻震.
  bool get isTexture => switch (this) {
    stream || streamBreak || streamCode || toolStart || toolDone || toolFail => true,
    _ => false,
  };

  /// Faint and quick, many in a row: only a linear motor plays them as beats ([Feel.fineMotor]).
  bool get isFine => isTexture || this == detent;
}
