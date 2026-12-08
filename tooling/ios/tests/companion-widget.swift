import Foundation

@main
struct CompanionWidgetContract {
  static func main() throws {
    var value = CompanionSnapshot()
    value.update(["name": "测试伙伴", "status": "玩耍中", "statusWaiting": "等你回来",
      "activity": "play", "bond": 2, "line": "你好", "saidAt": 10_000, "untilMs": 20_000])
    precondition(value.name == "测试伙伴" && value.bond == 2)
    precondition(value.displayStatus(at: Date(timeIntervalSince1970: 19)) == "玩耍中")
    precondition(value.displayStatus(at: Date(timeIntervalSince1970: 20)) == "等你回来")
    value.update(["status": "休息中"])
    precondition(value.line == "你好" && value.saidAt == 10_000)
    value.update(["line": NSNull(), "saidAt": NSNull(), "untilMs": NSNull(), "bond": NSNull()])
    precondition(value.line.isEmpty && value.saidAt == nil && value.untilMs == nil && value.bond == 0)
    value.update(["line": String(repeating: "鲸", count: 1000), "bond": 100,
      "untilMs": Double.infinity, "saidAt": -1])
    precondition(value.line.count == 512 && value.bond == 3 && value.untilMs == nil && value.saidAt == nil)
    value.update(["token": "synthetic-not-a-secret", "sessionId": "synthetic"])
    let data = try JSONEncoder().encode(value)
    let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    precondition(object["token"] == nil && object["sessionId"] == nil)
    let decoded = try JSONDecoder().decode(CompanionSnapshot.self, from: data)
    precondition(decoded == value)
    let legacyJSON = """
      {"name":"测试伙伴","status":"玩耍中","activity":"play","statusAsleep":"睡着了","statusWaiting":"等你回来","line":"上一次的话","bond":2,"saidAt":10000}
      """
    var legacy = try JSONDecoder().decode(CompanionSnapshot.self, from: Data(legacyJSON.utf8))
    precondition(legacy.line == "上一次的话" && legacy.saidAt == 10_000 && legacy.bond == 2)
    let archive = "ec4bcd6d-9186-4df9-aed5-1efe000c3b36"
    legacy.update(["memoryArchiveId": archive, "memoryControlRevision": 1, "line": "清除前的话", "saidAt": 20_000])
    precondition(legacy.line == "清除前的话" && legacy.saidAt == 20_000)
    legacy.update(["memoryArchiveId": archive, "memoryControlRevision": 2, "line": NSNull(), "saidAt": NSNull()])
    let cleared = try JSONEncoder().encode(legacy)
    let lateUpdates: [[String: Any]] = [
      ["memoryArchiveId": archive, "memoryControlRevision": 1, "line": "迟到的旧话", "saidAt": 21_000],
      ["line": "没有归属的旧话", "saidAt": 22_000],
    ]
    var current = try JSONDecoder().decode(CompanionSnapshot.self, from: cleared)
    current.update(["memoryArchiveId": archive, "memoryControlRevision": 2, "line": "刚说的新话", "saidAt": 23_000])
    precondition(current.line == "刚说的新话" && current.saidAt == 23_000)
    var restoredLines: [String] = []
    for fields in lateUpdates {
      var reopened = try JSONDecoder().decode(CompanionSnapshot.self, from: cleared)
      precondition(reopened.line.isEmpty && reopened.saidAt == nil)
      reopened.update(fields)
      if !reopened.line.isEmpty || reopened.saidAt != nil {
        restoredLines.append(fields["line"] as! String)
      }
    }
    precondition(restoredLines.isEmpty, "Late lines replaced the cleared snapshot: \(restoredLines)")
    print("PASS: widget snapshot merge, explicit clearing, bounds, expiry and display-only fields")
  }
}
