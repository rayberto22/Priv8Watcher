import AppIntents
import Foundation
import WatcherCore

/// "Mark police" — say it to Siri when you see police; the Review screen then shows what was around at that moment.
/// Hands-free only: never tap the phone while driving.
struct MarkPoliceIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Police Here"
    static let description = IntentDescription("Saves this moment and place so you can see what Watcher heard around it.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard AppModel.shared.session != nil else { return .result(dialog: "No Watcher drive is running.") }
        AppModel.shared.markPolice()
        return .result(dialog: "Marked.")
    }
}

/// "Maybe police" — like Mark police, for a car you aren't sure about. It counts half when Watcher learns.
struct MarkMaybePoliceIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Maybe Police"
    static let description = IntentDescription("Saves this moment and place as a car you aren't sure was police.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard AppModel.shared.session != nil else { return .result(dialog: "No Watcher drive is running.") }
        AppModel.shared.markPolice(unsure: true)
        return .result(dialog: "Marked as not sure.")
    }
}

/// "Mute camera" — right after a known-camera warning, so that camera never warns again (it's gone, or you pass it
/// every day). Hands-free, like Mark police. Undo with "Undo camera mute", or in Settings → Known cameras.
struct MuteCameraIntent: AppIntent {
    static let title: LocalizedStringResource = "Mute Last Camera Warning"
    static let description = IntentDescription("Stops warnings for the camera Watcher just warned about. Undo it with “Undo Camera Mute” or in Settings.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cams = AppModel.shared.cameras
        let last = cams.lastWarning()
        guard !last.isEmpty else { return .result(dialog: "There was no camera warning in the last 15 minutes.") }
        let done = cams.mute(last)
        guard !done.isEmpty else { return .result(dialog: "That camera is already muted.") }
        return .result(dialog: "Muted \(CameraWords.that(done)). Say “undo camera mute in Watcher” to bring it back.")
    }
}

struct UndoCameraMuteIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Camera Mute"
    static let description = IntentDescription("Warns again for the camera you muted most recently.")
    static let supportedModes: IntentModes = .background

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let back = AppModel.shared.cameras.undoLastMute()
        guard !back.isEmpty else { return .result(dialog: "No cameras are muted.") }
        return .result(dialog: "Unmuted \(CameraWords.that(back)). You'll be warned again.")
    }
}

enum CameraWords {
    /// "that Flock camera", "those 2 Flock cameras", "those 3 cameras".
    static func that(_ cams: [KnownCamera]) -> String {
        guard let first = cams.first else { return "" }
        if cams.count == 1 { return "that \(first.spokenName)" }
        let same = cams.allSatisfy { $0.spokenName == first.spokenName }
        return "those \(cams.count) \(same ? first.spokenName : "camera")s"
    }
}

struct WatcherShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartDriveIntent(), phrases: ["Start \(.applicationName) drive", "Start \(.applicationName)"],
                    shortTitle: "Start Drive", systemImageName: "car")
        AppShortcut(intent: EndDriveIntent(), phrases: ["End \(.applicationName) drive", "Stop \(.applicationName)"],
                    shortTitle: "End Drive", systemImageName: "stop.circle")
        AppShortcut(intent: MarkPoliceIntent(), phrases: ["Mark police in \(.applicationName)", "\(.applicationName) mark police"],
                    shortTitle: "Mark Police", systemImageName: "mappin.and.ellipse")
        AppShortcut(intent: MarkMaybePoliceIntent(), phrases: ["\(.applicationName) maybe police", "Maybe police in \(.applicationName)",
                                                               "\(.applicationName) not sure police"],
                    shortTitle: "Maybe Police", systemImageName: "questionmark.circle")
        AppShortcut(intent: MuteCameraIntent(), phrases: ["Mute camera in \(.applicationName)", "\(.applicationName) mute camera",
                                                          "Mute that camera in \(.applicationName)"],
                    shortTitle: "Mute Camera", systemImageName: "speaker.slash")
        AppShortcut(intent: UndoCameraMuteIntent(), phrases: ["Undo camera mute in \(.applicationName)", "\(.applicationName) unmute camera"],
                    shortTitle: "Undo Camera Mute", systemImageName: "speaker.wave.2")
    }
}

/// The app side of the shared Start/End drive intents (Shared/DriveIntents.swift).
enum DriveControl {
    @MainActor static func start() -> String {
        AppModel.shared.startDrive(origin: .intent)
        return "Watcher is listening."
    }

    @MainActor static func end() -> String {
        guard AppModel.shared.session != nil else { return "No Watcher drive is running." }
        AppModel.shared.endDrive(reason: "End intent")
        return "Watcher drive saved."
    }
}
