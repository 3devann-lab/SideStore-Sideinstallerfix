//
//  NextExpiryWidget.swift
//  AltWidgetExtension
//

import SwiftUI
import WidgetKit

struct NextExpiryEntry: TimelineEntry {
    var date: Date
    var app: AppSnapshot?
    var total: Int
}

struct NextExpiryProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextExpiryEntry {
        NextExpiryEntry(date: Date(), app: nil, total: 0)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextExpiryEntry) -> Void) {
        completion(makeEntry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextExpiryEntry>) -> Void) {
        let now = Date()
        var entries = [makeEntry(at: now)]
        for hour in stride(from: 3, through: 24, by: 3) {
            if let date = Calendar.current.date(byAdding: .hour, value: hour, to: now) {
                entries.append(makeEntry(at: date))
            }
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private func makeEntry(at date: Date) -> NextExpiryEntry {
        let snapshot = WidgetDataManager.shared.fetchSnapshot()
        let apps = (snapshot.activeApps.isEmpty ? snapshot.allApps : snapshot.activeApps).map { AppSnapshot(item: $0) }
        let soonest = apps.min { $0.expirationDate < $1.expirationDate }
        return NextExpiryEntry(date: date, app: soonest, total: apps.count)
    }
}

struct NextExpiryWidget: Widget {
    private let kind = "SideStoreNextExpiry"

    private var families: [WidgetFamily] {
        if #available(iOSApplicationExtension 16.0, *) {
            return [.systemSmall, .accessoryRectangular, .accessoryInline, .accessoryCircular]
        }
        return [.systemSmall]
    }

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextExpiryProvider()) { entry in
            NextExpiryView(entry: entry)
        }
        .supportedFamilies(families)
        .configurationDisplayName("Next to Expire")
        .description("The sideloaded app that needs a refresh first.")
    }
}

private struct NextExpiryView: View {
    let entry: NextExpiryEntry
    @Environment(\.widgetFamily) private var family

    private var daysLeft: Int {
        guard let app = entry.app else { return 0 }
        return max(app.expirationDate.numberOfCalendarDays(since: entry.date), 0)
    }

    private var fraction: Double {
        guard let app = entry.app else { return 0 }
        let total = max(app.expirationDate.timeIntervalSince(app.refreshedDate), 1)
        let left = max(app.expirationDate.timeIntervalSince(entry.date), 0)
        return min(left / total, 1)
    }

    private var tint: Color {
        if daysLeft <= 1 { return .red }
        if daysLeft <= 2 { return .orange }
        return Color(entry.app?.tintColor ?? .systemTeal)
    }

    private var daysText: String {
        daysLeft == 1 ? "1 day" : "\(daysLeft) days"
    }

    var body: some View {
        content
            .widgetURL(URL(string: "sidestore://refresh"))
    }

    @ViewBuilder
    private var content: some View {
        if #available(iOSApplicationExtension 16.0, *) {
            switch family {
            case .accessoryInline:
                if let app = entry.app {
                    Text("\(app.name): \(daysText)")
                } else {
                    Text("No apps")
                }
            case .accessoryCircular:
                ZStack {
                    ring(lineWidth: 5)
                    Text("\(daysLeft)").font(.system(size: 18, weight: .bold, design: .rounded))
                }
                .widgetBackground(Color.clear)
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    ZStack {
                        ring(lineWidth: 4)
                        Text("\(daysLeft)").font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .frame(width: 38, height: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Next to expire").font(.caption2).foregroundColor(.secondary)
                        Text(entry.app?.name ?? "No apps").font(.headline).lineLimit(1)
                        Text(entry.app == nil ? "" : daysText + " left").font(.caption)
                    }
                    Spacer(minLength: 0)
                }
                .widgetBackground(Color.clear)
            default:
                small
            }
        } else {
            small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let icon = entry.app?.icon {
                    Image(uiImage: icon)
                        .resizable()
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: "app.badge.checkmark")
                        .font(.system(size: 28))
                        .foregroundColor(tint)
                }
                Spacer()
                ZStack {
                    ring(lineWidth: 5)
                    Text("\(daysLeft)").font(.system(size: 15, weight: .bold, design: .rounded))
                }
                .frame(width: 44, height: 44)
            }
            Spacer(minLength: 0)
            Text("Next to expire")
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
            Text(entry.app?.name ?? "No apps yet")
                .font(.headline)
                .lineLimit(1)
            Text(entry.app == nil ? "Install one in SideStore" : daysText + " left")
                .font(.caption)
                .foregroundColor(tint)
        }
        .padding(2)
        .widgetBackground(LinearGradient(colors: [tint.opacity(0.35), Color(.systemBackground)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func ring(lineWidth: CGFloat) -> some View {
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(fraction))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentableIfAvailable()
        }
    }
}
