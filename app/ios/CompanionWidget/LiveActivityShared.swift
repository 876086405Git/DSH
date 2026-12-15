import ActivityKit
import AppIntents
import Foundation
import Security

// The pet's live activity on the lock screen and in the Dynamic Island. Compiled into
// both Runner (Runner/IOSLiveActivity.swift tells ActivityKit what to show) and the
// widget extension (LiveActivityWidget.swift draws it).

/// Everything that changes is in the content state, nothing in the attributes: one
/// activity follows the pet from one conversation to the next while the app is in the
/// background, where iOS won't let it start another.
@available(iOS 16.2, *)
struct DSHLiveAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    /// running, waiting, done or failed: `LiveKind` in lib/notify/live_activity.dart.
    var kind: String
    /// The pet state its picture is from.
    var mood: String
    /// The conversation's title, masked. Dynamic Island shows it directly; the lock screen
    /// marks it `.privacySensitive()` so iOS redacts it while locked per user settings.
    var title: String
    /// What is going on, in words fit for the lock screen.
    var text: String
    /// A word or two: 待确认, 完成.
    var chip: String
    /// When the run started, for the clock; with [until], how long it took.
    var since: Date?
    var until: Date?
    /// The conversation a tap opens.
    var host: String
    var session: String
    var event: String?
    /// Pending approval request ID when `kind == "waiting"` and inline approval is allowed.
    var requestId: String?
    /// Extra concurrent active runs or pending items (0 when single).
    var badgeCount: Int
    /// The pet's still in [LiveArtStore]; nil without a pet.
    var art: String?
    var pixelArt: Bool
    /// The theme's accent, ARGB, on light and on dark surroundings.
    var tint: UInt32
    var tintDark: UInt32
    /// 停止 can work: the conversation is on the host the app is on.
    var canStop: Bool
    /// Words the extension can't look up itself, in the app's language.
    var stopLabel: String
    var staleLabel: String
    var approveLabel: String
    var declineLabel: String

    enum CodingKeys: String, CodingKey {
      case kind, mood, title, text, chip, since, until, host, session, event
      case requestId, badgeCount, art, pixelArt, tint, tintDark, canStop
      case stopLabel, staleLabel, approveLabel, declineLabel
    }

    init(
      kind: String,
      mood: String,
      title: String,
      text: String,
      chip: String,
      since: Date?,
      until: Date?,
      host: String,
      session: String,
      event: String?,
      requestId: String? = nil,
      badgeCount: Int = 0,
      art: String?,
      pixelArt: Bool,
      tint: UInt32,
      tintDark: UInt32,
      canStop: Bool,
      stopLabel: String,
      staleLabel: String,
      approveLabel: String = "Allow",
      declineLabel: String = "Deny"
    ) {
      self.kind = kind
      self.mood = mood
      self.title = title
      self.text = text
      self.chip = chip
      self.since = since
      self.until = until
      self.host = host
      self.session = session
      self.event = event
      self.requestId = requestId
      self.badgeCount = badgeCount
      self.art = art
      self.pixelArt = pixelArt
      self.tint = tint
      self.tintDark = tintDark
      self.canStop = canStop
      self.stopLabel = stopLabel
      self.staleLabel = staleLabel
      self.approveLabel = approveLabel
      self.declineLabel = declineLabel
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = try c.decode(String.self, forKey: .kind)
      mood = try c.decode(String.self, forKey: .mood)
      title = try c.decode(String.self, forKey: .title)
      text = try c.decode(String.self, forKey: .text)
      chip = try c.decode(String.self, forKey: .chip)
      since = try c.decodeIfPresent(Date.self, forKey: .since)
      until = try c.decodeIfPresent(Date.self, forKey: .until)
      host = try c.decode(String.self, forKey: .host)
      session = try c.decode(String.self, forKey: .session)
      event = try c.decodeIfPresent(String.self, forKey: .event)
      requestId = try c.decodeIfPresent(String.self, forKey: .requestId)
      badgeCount = try c.decodeIfPresent(Int.self, forKey: .badgeCount) ?? 0
      art = try c.decodeIfPresent(String.self, forKey: .art)
      pixelArt = try c.decodeIfPresent(Bool.self, forKey: .pixelArt) ?? false
      tint = try c.decode(UInt32.self, forKey: .tint)
      tintDark = try c.decode(UInt32.self, forKey: .tintDark)
      canStop = try c.decodeIfPresent(Bool.self, forKey: .canStop) ?? false
      stopLabel = try c.decodeIfPresent(String.self, forKey: .stopLabel) ?? "Stop"
      staleLabel = try c.decodeIfPresent(String.self, forKey: .staleLabel) ?? "Not updating"
      approveLabel = try c.decodeIfPresent(String.self, forKey: .approveLabel) ?? "Allow"
      declineLabel = try c.decodeIfPresent(String.self, forKey: .declineLabel) ?? "Deny"
    }

    /// Actively running (has a ticking timer and stale refresh schedule).
    var isRunning: Bool { kind == "running" }

    /// Waiting for user approval or answer (urgent; must never degrade to stale/paused).
    var isWaiting: Bool { kind == "waiting" }

    /// Non-terminal activity (running or waiting).
    var isOngoing: Bool { isRunning || isWaiting }

    /// Backwards-compatible alias for ongoing state.
    var running: Bool { isOngoing }

    /// Whether inline Allow / Deny actions can be rendered on the card.
    var canApproveInline: Bool {
      isWaiting && (requestId.map { !$0.isEmpty } ?? false)
    }

    /// Opens the conversation, like a tap on its notification (NotifyTaps).
    var url: URL? {
      var parts = URLComponents()
      parts.scheme = "dshgo"
      parts.host = "live"
      let eventValue = requestId ?? event
      parts.queryItems = [URLQueryItem(name: "host", value: host), URLQueryItem(name: "sessionId", value: session)]
        + (eventValue.map { [URLQueryItem(name: "eventId", value: $0)] } ?? [])
      return parts.url
    }
  }
}

/// The pet's current still. The extension can read neither the app's assets nor its
/// files, so the app draws the picture and leaves it in the companion widget's Keychain
/// group: unlike an App Group it needs nothing more in a provisioning profile, and it
/// stays readable on the lock screen after the first unlock.
enum LiveArtStore {
  static let maxBytes = 262_144
  private static let service = "dsh.live.art.v1"

  private struct Stored: Codable {
    let key: String
    let png: Data
  }

  private static func query() -> [String: Any]? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "DSHCompanionAccessGroup") as? String,
      !group.isEmpty, !group.contains("$(") else { return nil }
    return [kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: "pet",
      kSecAttrAccessGroup as String: group]
  }

  /// The still saved under [key]; nil when another one has taken its place.
  static func load(_ key: String) -> Data? {
    guard var request = query() else { return nil }
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data, data.count <= maxBytes + 4096,
      let stored = try? PropertyListDecoder().decode(Stored.self, from: data), stored.key == key
    else { return nil }
    return stored.png
  }

  @discardableResult
  static func save(key: String, png: Data) -> OSStatus {
    guard png.count <= maxBytes, var request = query() else { return errSecParam }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    guard let data = try? encoder.encode(Stored(key: key, png: png)) else { return errSecParam }
    let attributes: [String: Any] = [kSecValueData as String: data,
      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
    guard status == errSecItemNotFound else { return status }
    request.merge(attributes) { _, new in new }
    return SecItemAdd(request as CFDictionary, nil)
  }
}

/// 停止 on the live activity. iOS runs it in the app's process, which hands it to Dart:
/// the floating pet's stop, with the same checks (the pet's conversation, on the host
/// the app is on).
@available(iOS 17.0, *)
struct DSHLiveStopIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Stop"
  static var isDiscoverable: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Host")
  var host: String

  @Parameter(title: "Conversation")
  var session: String

  /// Set by the app; nil in the widget extension, where this never runs.
  static var handler: ((String, String) async -> Void)?

  init() {}

  init(host: String, session: String) {
    self.host = host
    self.session = session
  }

  func perform() async throws -> some IntentResult {
    await Self.handler?(host, session)
    return .result()
  }
}

/// Inline Allow / Deny on a waiting approval live activity (iOS 17+).
/// Runs in the app's process via [handler], never inside the widget extension.
@available(iOS 17.0, *)
struct DSHLiveApprovalIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Respond to Approval"
  static var isDiscoverable: Bool = false
  static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

  @Parameter(title: "Host")
  var host: String

  @Parameter(title: "Conversation")
  var sessionId: String

  @Parameter(title: "Request")
  var requestId: String

  @Parameter(title: "Decision")
  var decision: String

  /// Set by the app; nil in the widget extension, where this never runs.
  static var handler: ((String, String, String, String) async -> Void)?

  init() {}

  init(host: String, sessionId: String, requestId: String, decision: String) {
    self.host = host
    self.sessionId = sessionId
    self.requestId = requestId
    self.decision = decision
  }

  func perform() async throws -> some IntentResult {
    await Self.handler?(host, sessionId, requestId, decision)
    return .result()
  }
}
