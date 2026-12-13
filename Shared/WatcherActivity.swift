import ActivityKit
import Foundation

/// The Live Activity shown on the Lock Screen, Dynamic Island and CarPlay Dashboard during a drive.
struct WatcherActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var level: Int
        var headline: String
        var detail: String
        var hitCount: Int
    }
    var startedAt: Date
}
