import AppIntents
import SwiftUI
import WidgetKit

struct StatusEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry {
        StatusEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) {
        completion(StatusEntry(date: Date(), snapshot: context.isPreview ? .preview : WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        let snap = WidgetSnapshot.load()
        let now = Date()
        var entries = [StatusEntry(date: now, snapshot: snap)]
        // A hit fades from "current" after 2 minutes: add an entry for that moment.
        if snap.driving, let t = snap.lastHitAt, t.addingTimeInterval(120) > now {
            entries.append(StatusEntry(date: t.addingTimeInterval(121), snapshot: snap))
        }
        // The app reloads the widget when something changes; this is only a safety refresh.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
}

extension WidgetSnapshot {
    static let preview = WidgetSnapshot(driving: true, driveStart: Date().addingTimeInterval(-754), alertCount: 1,
                                        hitCount: 2, lastHeadline: "Possible police vehicle", lastLevel: 3,
                                        lastHitAt: Date().addingTimeInterval(-30), lastDriveEnd: nil,
                                        lastDriveMiles: nil, dongleConnected: true, updated: Date())
}

private extension String {
    var capitalizingFirst: String { prefix(1).uppercased() + dropFirst() }
}

private func levelColor(_ level: Int) -> Color {
    switch level {
    case 3: return .red
    case 2: return .orange
    case 1: return .blue
    default: return .gray
    }
}

struct WatcherStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.widgetKind, provider: StatusProvider()) { entry in
            StatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Watcher")
        .description("Drive status, the last hit, and a Start / End button.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct StatusWidgetView: View {
    let entry: StatusEntry
    @Environment(\.widgetFamily) private var family

    private var s: WidgetSnapshot { entry.snapshot }
    private var level: Int { s.currentLevel(at: entry.date) }
    private var title: String {
        if !s.driving { return "Not running" }
        // "Possible police vehicle" → "Police vehicle": the widget is small; the app says "possible".
        let h = s.lastHeadline.map { $0.hasPrefix("Possible ") ? String($0.dropFirst(9)).capitalizingFirst : $0 } ?? "Hit"
        return level > 0 ? h : "Watching"
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Home Screen

    private var badge: some View {
        Circle().fill(levelColor(level).gradient)
            .frame(width: 34, height: 34)
            .overlay(Image(systemName: s.driving ? (level > 0 ? "exclamationmark" : "eye") : "eye.slash")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(.white))
    }

    private var startEndButton: some View {
        Group {
            if s.driving {
                Button(intent: EndDriveIntent()) {
                    Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .tint(.gray)
            } else {
                Button(intent: StartDriveIntent()) {
                    Label("Start", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .tint(.orange)
            }
        }
        .font(.caption.bold())
        .buttonStyle(.borderedProminent)
    }

    private var detailLine: some View {
        Group {
            // Only a running drive has a clock. (Not driving it once counted up from the last drive: no use to anyone.)
            if s.driving, let start = s.driveStart {
                Text(start, style: .timer).monospacedDigit()
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                badge
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(s.alertCount)").font(.title2.bold().monospacedDigit())
                    Text("alerts").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Text(title).font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
            detailLine
            Spacer(minLength: 0)
            startEndButton
        }
        .containerBackground(for: .widget) { Color(red: 0.07, green: 0.09, blue: 0.16) }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    badge
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(s.driving ? (s.camerasOnly == true ? "Camera warnings only" : s.dongleConnected ? "Dongle connected" : "Dongle not connected") : "Watcher")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                detailLine
                Spacer(minLength: 0)
                startEndButton
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(s.driving ? "THIS DRIVE" : "LAST DRIVE").font(.caption2.bold()).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(s.alertCount)").font(.title.bold().monospacedDigit())
                    Text("alerts").font(.caption).foregroundStyle(.secondary)
                }
                Text("\(s.hitCount) hit\(s.hitCount == 1 ? "" : "s")\(s.lastDriveMiles.map { String(format: " · %.1f mi", $0) } ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
                if let h = s.lastHeadline, let t = s.lastHitAt {
                    Text("Last: \(h)").font(.caption2).lineLimit(1)
                    Text(t, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .containerBackground(for: .widget) { Color(red: 0.07, green: 0.09, blue: 0.16) }
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: s.driving ? (level > 0 ? "exclamationmark.triangle.fill" : "eye") : "eye.slash")
                    .font(.system(size: 16, weight: .semibold))
                Text(s.driving ? "\(s.alertCount)" : "off").font(.caption2.bold())
            }
        }
        .widgetAccentable()
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(title, systemImage: s.driving ? (level > 0 ? "exclamationmark.triangle.fill" : "eye") : "eye.slash")
                .font(.headline).widgetAccentable().lineLimit(1)
            if s.driving, let start = s.driveStart {
                HStack(spacing: 4) {
                    Text(start, style: .timer).monospacedDigit()
                    Text("· \(s.alertCount) alert\(s.alertCount == 1 ? "" : "s")")
                }
                .font(.caption)
            } else {
                Text(s.lastDriveEnd == nil ? "No drives yet" : "Last drive: \(s.alertCount) alerts").font(.caption)
            }
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Label(s.driving ? "Watcher · \(s.alertCount) alert\(s.alertCount == 1 ? "" : "s")" : "Watcher off",
              systemImage: s.driving ? "eye" : "eye.slash")
            .containerBackground(for: .widget) { Color.clear }
    }
}

#Preview(as: .systemSmall) {
    WatcherStatusWidget()
} timeline: {
    StatusEntry(date: .now, snapshot: .preview)
    StatusEntry(date: .now, snapshot: .empty)
}

#Preview(as: .systemMedium) {
    WatcherStatusWidget()
} timeline: {
    StatusEntry(date: .now, snapshot: .preview)
}
