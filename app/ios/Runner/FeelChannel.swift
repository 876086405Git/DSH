import AudioToolbox
import CoreHaptics
import Flutter
import UIKit

// 声音与触感: dsh/feel (lib/feel/feel.dart), after android/.../feel/FeelPlugin.kt.
//
// Every haptic is a few beats (lib/feel/feel_patterns.dart) — when, how strong, how
// sharp, and for a swell how long it builds — and Core Haptics plays exactly
// that: a transient per tap, a continuous event whose strength rises for a
// swell. A phone without Core Haptics gets the nearest UIFeedbackGenerator per
// tap. Sounds are system sounds: they mix with other audio, never touch the
// audio session, and the silent switch mutes them.

final class FeelChannel {
  private struct Beat {
    let at: Double  // seconds
    let intensity: Float
    let sharpness: Float
    let swell: Double  // seconds; 0 for a tap
  }

  private let methods: FlutterMethodChannel
  private var sounds: [String: SystemSoundID] = [:]
  private var beats: [String: [Beat]] = [:]
  private var patterns: [String: CHHapticPattern] = [:]
  private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
  private var engine: CHHapticEngine?
  /// The player of each haptic last started, and a count that cancels its fallback's later beats.
  private var players: [String: CHHapticPatternPlayer] = [:]
  private var generations: [String: Int] = [:]

  init(messenger: any FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "dsh/feel", binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "probe":
        // Core Haptics is the Taptic Engine: fine enough for the faint, quick beats.
        result(["haptics": true, "sounds": true, "motor": supportsHaptics ? "composed" : "basic"])
      case "patterns":
        if let raw = call.arguments as? [String: [[NSNumber]]] { self.setPatterns(raw) }
        result(nil)
      case "haptic":
        if let name = call.arguments as? String { self.haptic(name) }
        result(nil)
      case "load":
        if let files = call.arguments as? [String: String] { self.load(files) }
        result(nil)
      case "play":
        if let name = call.arguments as? String, let id = self.sounds[name] { AudioServicesPlaySystemSound(id) }
        result(nil)
      case "stop":
        // A system sound can't be cut short once it plays; Dart still keeps one that hasn't started
        // from starting (Feel.hush). The haptic of that name stops (the launch's runs over two seconds).
        if let name = call.arguments as? String { self.stopHaptic(name) }
        result(nil)
      case "stopPending":
        // Nothing waits here: a system sound plays when asked or not at all.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    for id in sounds.values { AudioServicesDisposeSystemSoundID(id) }
    engine?.stop()
  }

  private func setPatterns(_ raw: [String: [[NSNumber]]]) {
    beats = raw.mapValues { list in
      list.compactMap { values in
        guard values.count == 4 else { return nil }
        return Beat(
          at: values[0].doubleValue / 1000,
          intensity: min(max(values[1].floatValue, 0), 1),
          sharpness: min(max(values[2].floatValue, 0), 1),
          swell: values[3].doubleValue / 1000)
      }
    }
    patterns = [:]
  }

  private func haptic(_ name: String) {
    guard let list = beats[name], !list.isEmpty else { return }
    generations[name, default: 0] += 1
    guard supportsHaptics, let pattern = pattern(name, list), let engine = startedEngine() else {
      return generators(list, name)
    }
    do {
      let player = try engine.makePlayer(with: pattern)
      players[name] = player
      try player.start(atTime: CHHapticTimeImmediate)
    } catch {
      generators(list, name)
    }
  }

  private func stopHaptic(_ name: String) {
    generations[name, default: 0] += 1
    if let player = players.removeValue(forKey: name) {
      try? player.stop(atTime: CHHapticTimeImmediate)
    }
  }

  private func pattern(_ name: String, _ list: [Beat]) -> CHHapticPattern? {
    if let made = patterns[name] { return made }
    var events: [CHHapticEvent] = []
    var curves: [CHHapticParameterCurve] = []
    for beat in list {
      let parameters = [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: beat.intensity),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: beat.sharpness),
      ]
      if beat.swell > 0 {
        events.append(
          CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: beat.at, duration: beat.swell))
        // From nothing up to its strength, the last stretch the steepest.
        curves.append(
          CHHapticParameterCurve(
            parameterID: .hapticIntensityControl,
            controlPoints: [
              .init(relativeTime: 0, value: 0),
              .init(relativeTime: beat.swell * 0.6, value: 0.35),
              .init(relativeTime: beat.swell, value: 1),
            ],
            relativeTime: beat.at))
      } else {
        events.append(CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: beat.at))
      }
    }
    let made = try? CHHapticPattern(events: events, parameterCurves: curves)
    patterns[name] = made
    return made
  }

  /// The engine, running: it stops itself when idle and is started again here.
  private func startedEngine() -> CHHapticEngine? {
    if engine == nil {
      guard let made = try? CHHapticEngine() else { return nil }
      made.playsHapticsOnly = true
      made.isAutoShutdownEnabled = true
      made.resetHandler = { [weak made] in try? made?.start() }
      engine = made
    }
    do {
      try engine?.start()
    } catch {
      return nil
    }
    return engine
  }

  /// No Core Haptics: each tap as the nearest generator, on time.
  private func generators(_ list: [Beat], _ name: String) {
    let generation = generations[name, default: 0]
    for beat in list where beat.swell == 0 {
      let play = {
        switch (beat.intensity, beat.sharpness) {
        case (..<0.42, _): UISelectionFeedbackGenerator().selectionChanged()
        case (_, ..<0.4): UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: CGFloat(beat.intensity))
        case (_, 0.75...): UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: CGFloat(beat.intensity))
        default: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: CGFloat(beat.intensity))
        }
      }
      if beat.at == 0 {
        play()
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + beat.at) { [weak self] in
          guard self?.generations[name] == generation else { return }
          play()
        }
      }
    }
  }

  private func load(_ files: [String: String]) {
    for (name, path) in files where sounds[name] == nil {
      var id: SystemSoundID = 0
      if AudioServicesCreateSystemSoundID(URL(fileURLWithPath: path) as CFURL, &id) == noErr {
        sounds[name] = id
      }
    }
  }
}
