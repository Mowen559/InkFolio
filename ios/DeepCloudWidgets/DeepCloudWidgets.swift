import SwiftUI
import WidgetKit

struct DeepCloudWidgetItem: Codable, Identifiable {
  let id: String
  let title: String
  let subtitle: String
  let deepLink: String
  let updatedAtMs: Int64
}

struct DeepCloudWidgetSnapshot: Codable {
  let version: Int
  let items: [DeepCloudWidgetItem]
}

struct DeepCloudWidgetEntry: TimelineEntry {
  let date: Date
  let items: [DeepCloudWidgetItem]
}

struct DeepCloudWidgetProvider: TimelineProvider {
  private static let appGroupId = "group.com.deepcloud.mobile"
  private static let snapshotKey = "deepcloud_widget_snapshot_v1"

  func placeholder(in context: Context) -> DeepCloudWidgetEntry {
    DeepCloudWidgetEntry(date: Date(), items: [])
  }

  func getSnapshot(in context: Context, completion: @escaping (DeepCloudWidgetEntry) -> Void) {
    completion(DeepCloudWidgetEntry(date: Date(), items: loadItems()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<DeepCloudWidgetEntry>) -> Void) {
    let entry = DeepCloudWidgetEntry(date: Date(), items: loadItems())
    let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
    completion(Timeline(entries: [entry], policy: .after(next)))
  }

  private func loadItems() -> [DeepCloudWidgetItem] {
    guard let defaults = UserDefaults(suiteName: Self.appGroupId),
          let raw = defaults.string(forKey: Self.snapshotKey),
          let data = raw.data(using: .utf8),
          let decoded = try? JSONDecoder().decode(DeepCloudWidgetSnapshot.self, from: data) else {
      return []
    }
    return Array(decoded.items.prefix(3))
  }
}

struct DeepCloudWidgetEntryView: View {
  @Environment(\.widgetFamily) private var family
  let entry: DeepCloudWidgetEntry

  var body: some View {
    if entry.items.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Text("DeepCloud")
          .font(.headline)
        Text("暂无最近记录")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .padding()
      .widgetURL(URL(string: "deepcloud://home"))
    } else if family == .systemSmall {
      let first = entry.items[0]
      VStack(alignment: .leading, spacing: 6) {
        Text("最近记录")
          .font(.caption2)
          .foregroundStyle(.secondary)
        Text(first.title)
          .font(.subheadline.weight(.semibold))
          .lineLimit(2)
        if !first.subtitle.isEmpty {
          Text(first.subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .padding()
      .widgetURL(URL(string: first.deepLink) ?? URL(string: "deepcloud://home"))
    } else {
      VStack(alignment: .leading, spacing: 6) {
        Text("最近记录")
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        ForEach(entry.items.prefix(3)) { item in
          Link(destination: URL(string: item.deepLink) ?? URL(string: "deepcloud://home")!) {
            HStack {
              Text(item.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
              Spacer()
              if !item.subtitle.isEmpty {
                Text(item.subtitle)
                  .font(.caption2)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
            }
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .padding()
    }
  }
}

@main
struct DeepCloudWidgets: Widget {
  let kind: String = "DeepCloudWidgets"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: DeepCloudWidgetProvider()) { entry in
      DeepCloudWidgetEntryView(entry: entry)
    }
    .configurationDisplayName("DeepCloud 最近记录")
    .description("快速查看与直达本地最近观看或收藏的条目。")
    .supportedFamilies([.systemSmall, .systemMedium])
  }
}
