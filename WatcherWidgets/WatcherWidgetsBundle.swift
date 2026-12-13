import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WatcherWidgetsBundle: WidgetBundle {
    var body: some Widget {
        WatcherStatusWidget()
        WatcherDriveControl()
        WatcherLiveActivity()
    }
}

private func levelColor(_ level: Int) -> Color {
    switch level {
    case 3: return .red
    case 2: return .orange
    case 1: return .blue
    default: return .gray
    }
}

private func levelSymbol(_ level: Int) -> String { level == 0 ? "eye" : "exclamationmark.triangle.fill" }

/// Lock Screen, Dynamic Island, and (iOS 26) the CarPlay Dashboard via the small family. Non-interactive.
struct WatcherLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WatcherActivityAttributes.self) { context in
            LockScreenView(state: context.state, stale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: levelSymbol(context.state.level)).foregroundStyle(levelColor(context.state.level)).font(.title2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading) {
                        Text(context.state.headline).font(.headline)
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.hitCount)").font(.title2.monospacedDigit())
                }
            } compactLeading: {
                Image(systemName: levelSymbol(context.state.level)).foregroundStyle(levelColor(context.state.level))
            } compactTrailing: {
                Text(context.isStale ? "–" : "\(context.state.hitCount)").monospacedDigit()
            } minimal: {
                Image(systemName: levelSymbol(context.state.level)).foregroundStyle(levelColor(context.state.level))
            }
        }
        .supplementalActivityFamilies([.small])
    }
}

struct LockScreenView: View {
    let state: WatcherActivityAttributes.ContentState
    let stale: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(levelColor(state.level).gradient)
                .frame(width: family == .small ? 28 : 40, height: family == .small ? 28 : 40)
                .overlay(Image(systemName: levelSymbol(state.level)).foregroundStyle(.white).font(family == .small ? .caption : .body))
            VStack(alignment: .leading, spacing: 2) {
                Text(stale ? "Watcher (no update)" : state.headline).font(family == .small ? .subheadline.bold() : .headline)
                    .foregroundStyle(.white)
                if family != .small || !state.detail.isEmpty {
                    Text(state.detail).font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            Spacer()
            if family != .small {
                VStack {
                    Text("\(state.hitCount)").font(.title2.monospacedDigit().bold()).foregroundStyle(.white)
                    Text("alerts").font(.caption2).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .padding()
    }
}
