import Foundation

/// What the home-screen and Lock Screen widgets show. The app writes it to the shared App Group whenever something
/// worth showing changes (drive start/end, a new alert); the widget only reads it. Small and self-contained, because
/// the widget extension doesn't link WatcherCore.
struct WidgetSnapshot: Codable, Equatable {
    /// A drive is running.
    var driving: Bool
    var driveStart: Date?
    /// Alerts so far this drive, or on the last drive when not driving.
    var alertCount: Int
    /// Hits (incidents with a level) this drive / last drive.
    var hitCount: Int
    /// Most recent alerting hit.
    var lastHeadline: String?
    /// 0 none, 1 info, 2 caution, 3 alert.
    var lastLevel: Int
    var lastHitAt: Date?
    /// Last finished drive, when not driving.
    var lastDriveEnd: Date?
    var lastDriveMiles: Double?
    var dongleConnected: Bool
    var updated: Date
    /// No dongle: camera warnings only (nil in snapshots written before this existed).
    var camerasOnly: Bool?

    static let empty = WidgetSnapshot(driving: false, driveStart: nil, alertCount: 0, hitCount: 0, lastHeadline: nil,
                                      lastLevel: 0, lastHitAt: nil, lastDriveEnd: nil, lastDriveMiles: nil,
                                      dongleConnected: false, updated: .distantPast)

    /// From Info.plist (set by WATCHER_BUNDLE_PREFIX in Signing.xcconfig), so each builder signs with their own group.
    static let appGroup = Bundle.main.object(forInfoDictionaryKey: "WatcherAppGroup") as? String ?? "group.com.example.Watcher"
    static let widgetKind = "WatcherStatus"
    static let controlKind = "WatcherDriveToggle"
    private static let key = "widget.snapshot"

    static func load() -> WidgetSnapshot {
        guard let d = UserDefaults(suiteName: appGroup)?.data(forKey: key),
              let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: d) else { return .empty }
        return s
    }

    func save() {
        UserDefaults(suiteName: Self.appGroup)?.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// A hit stays "current" on the widget for 2 minutes, like the Drive screen.
    func currentLevel(at now: Date) -> Int {
        guard driving, let t = lastHitAt, now.timeIntervalSince(t) < 120 else { return 0 }
        return lastLevel
    }
}
