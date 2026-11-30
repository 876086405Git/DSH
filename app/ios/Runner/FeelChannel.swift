import AudioToolbox
import Flutter
import UIKit

// 声音与触感: dsh/feel (lib/feel/feel.dart), after android/.../feel/FeelPlugin.kt.
// Haptics are the Taptic Engine's own generators; the soft ones for a reply's
// streaming and a switch going off are what Flutter's HapticFeedback can't ask
// for. Sounds are system sounds: they mix with other audio, never touch the
// audio session, and the silent switch mutes them.

final class FeelChannel {
  private let methods: FlutterMethodChannel
  private var sounds: [String: SystemSoundID] = [:]
  private lazy var stream = UIImpactFeedbackGenerator(style: .soft)

  init(messenger: any FlutterBinaryMessenger) {
    methods = FlutterMethodChannel(name: "dsh/feel", binaryMessenger: messenger)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "probe":
        result(["haptics": true, "sounds": true])
      case "haptic":
        if let kind = call.arguments as? String { self.haptic(kind) }
        result(nil)
      case "load":
        if let files = call.arguments as? [String: String] { self.load(files) }
        result(nil)
      case "play":
        if let name = call.arguments as? String, let id = self.sounds[name] { AudioServicesPlaySystemSound(id) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  deinit {
    for id in sounds.values { AudioServicesDisposeSystemSoundID(id) }
  }

  private func haptic(_ kind: String) {
    switch kind {
    case "tick": UISelectionFeedbackGenerator().selectionChanged()
    case "tap": UIImpactFeedbackGenerator(style: .light).impactOccurred()
    case "press": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    case "thud": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    case "on": UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.7)
    case "off": UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
    case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
    case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
    case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
    case "stream":
      stream.impactOccurred(intensity: 0.5)
      stream.prepare()
    default: break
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
