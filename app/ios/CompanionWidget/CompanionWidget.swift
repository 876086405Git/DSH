import SwiftUI
import WidgetKit

private struct CompanionEntry: TimelineEntry {
  let date: Date
  let snapshot: CompanionSnapshot
}

private struct CompanionProvider: TimelineProvider {
  func placeholder(in context: Context) -> CompanionEntry {
    CompanionEntry(date: Date(), snapshot: CompanionSnapshot())
  }
  func getSnapshot(in context: Context, completion: @escaping (CompanionEntry) -> Void) {
    completion(CompanionEntry(date: Date(), snapshot: context.isPreview ? CompanionSnapshot() : CompanionSnapshotStore.load()))
  }
  func getTimeline(in context: Context, completion: @escaping (Timeline<CompanionEntry>) -> Void) {
    let now = Date()
    let snapshot = CompanionSnapshotStore.load()
    var entries = [CompanionEntry(date: now, snapshot: snapshot)]
    if let until = snapshot.untilMs.map({ Date(timeIntervalSince1970: $0 / 1000) }), until > now {
      entries.append(CompanionEntry(date: until, snapshot: snapshot))
    }
    completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(1800))))
  }
}

private struct CompanionView: View {
  let entry: CompanionEntry
  @Environment(\.widgetFamily) private var family
  private var lang: String {
    for preferred in Locale.preferredLanguages {
      let lower = preferred.lowercased()
      if lower.hasPrefix("zh") { return "zh" }
      if lower.hasPrefix("ja") { return "ja" }
      if lower.hasPrefix("ru") { return "ru" }
      if lower.hasPrefix("es") { return "es" }
      if lower.hasPrefix("ko") { return "ko" }
      if lower.hasPrefix("en") { return "en" }
    }
    return "en"
  }
  private func words(en: String, zh: String, ja: String, ru: String, es: String, ko: String) -> String {
    switch lang {
    case "zh": return zh
    case "ja": return ja
    case "ru": return ru
    case "es": return es
    case "ko": return ko
    default: return en
    }
  }
  private var background: some View {
    LinearGradient(colors: [Color(red: 0.05, green: 0.20, blue: 0.29), Color(red: 0.10, green: 0.36, blue: 0.40)],
      startPoint: .topLeading, endPoint: .bottomTrailing)
  }
  private var content: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Image(systemName: "sparkles").font(.title2).foregroundColor(.mint)
        VStack(alignment: .leading, spacing: 2) {
          Text(entry.snapshot.name.isEmpty
            ? words(en: "Companion", zh: "伙伴小屋", ja: "コンパニオン", ru: "Компаньон", es: "Compañera", ko: "컴패니언")
            : entry.snapshot.name)
            .font(.headline).lineLimit(1)
          Text(entry.snapshot.displayStatus(at: entry.date).isEmpty
            ? words(en: "Come say hello", zh: "来陪我待一会儿", ja: "少し話そうよ", ru: "Загляни поздороваться", es: "Ven a saludar", ko: "잠깐 놀러 와요")
            : entry.snapshot.displayStatus(at: entry.date))
            .font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      Spacer(minLength: 0)
      Text(entry.snapshot.line.isEmpty
        ? words(en: "Tap to visit your companion", zh: "点一下，回到伙伴的小屋", ja: "タップしてコンパニオンの部屋へ", ru: "Нажмите, чтобы зайти к компаньону", es: "Toca para visitar a tu compañera", ko: "탭하여 컴패니언 방으로 이동")
        : entry.snapshot.line)
        .font(family == .systemSmall ? .caption : .subheadline)
        .lineLimit(family == .systemSmall ? 3 : 2).privacySensitive()
      HStack(spacing: 3) {
        ForEach(0..<3) { index in
          Image(systemName: index < entry.snapshot.bond ? "heart.fill" : "heart")
        }
        Spacer()
        Text("DSH Go").font(.caption2)
      }.font(.caption2).foregroundColor(.white.opacity(0.65))
    }.foregroundColor(.white).padding(4)
      .widgetURL(URL(string: "dshgo://open/companion"))
  }
  var body: some View {
    if #available(iOS 17.0, *) {
      content.containerBackground(for: .widget) { background }
    } else {
      content.padding(12).background(background)
    }
  }
}

/// The extension's widgets. It runs on iOS 15, and a bundle can't name the live
/// activity behind `if #available` there, so each OS gets a bundle of its own.
@main
enum DSHWidgets {
  @MainActor
  static func main() {
    if #available(iOS 16.2, *) {
      DSHWidgetsWithLiveActivity.main()
    } else {
      DSHHomeWidgets.main()
    }
  }
}

struct DSHHomeWidgets: WidgetBundle {
  var body: some Widget {
    DSHCompanionWidget()
  }
}

@available(iOS 16.2, *)
struct DSHWidgetsWithLiveActivity: WidgetBundle {
  var body: some Widget {
    DSHCompanionWidget()
    DSHLiveActivityWidget()
  }
}

struct DSHCompanionWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: CompanionSnapshotStore.kind, provider: CompanionProvider()) { entry in
      CompanionView(entry: entry)
    }
    .configurationDisplayName("Companion · 伙伴小屋")
    .description("Your companion’s latest words and activity. 查看伙伴的状态，点按回到小屋。")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}
