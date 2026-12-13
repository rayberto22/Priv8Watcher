import Foundation

/// Widget-extension stand-in. The Start/End intents are LiveActivityIntents, so iOS performs them in the app;
/// these are never reached from the widget.
enum DriveControl {
    @MainActor static func start() -> String { "Open Watcher to start a drive." }
    @MainActor static func end() -> String { "Open Watcher to end the drive." }
}
