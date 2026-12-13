import AppIntents
import Foundation

// Shared by the app and the widget extension so the widget can show Start/End buttons. Because these are
// LiveActivityIntents, iOS runs `perform` in the **app's** process even when a widget button triggers them; the
// widget's copy of `DriveControl` is never called. Running in the background also lets a Shortcuts automation
// ("When CarPlay connects") start a drive with the phone locked.

struct StartDriveIntent: AppIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Watcher Drive"
    static let description = IntentDescription("Starts listening for police gear through the Priv8 dongle.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(DriveControl.start())")
    }
}

struct EndDriveIntent: AppIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "End Watcher Drive"
    static let description = IntentDescription("Stops listening and saves the drive for review.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: "\(DriveControl.end())")
    }
}

/// The Control Center / Lock Screen / Action button toggle. Also a LiveActivityIntent, so it runs in the app's
/// process like the two above; the control reads the result back from the widget snapshot.
struct SetDriveIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Watcher Drive"
    static let description = IntentDescription("Starts or ends a Watcher drive.")
    static let supportedModes: IntentModes = .background
    static let isDiscoverable = false   // Shortcuts already has Start / End Watcher Drive

    @Parameter(title: "Driving")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = value ? DriveControl.start() : DriveControl.end()
        return .result()
    }
}
