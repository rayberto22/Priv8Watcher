import AppIntents
import SwiftUI
import WidgetKit

/// Control Center, Lock Screen and Action button toggle: on = a drive is running.
struct WatcherDriveControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetSnapshot.controlKind, provider: DriveValueProvider()) { driving in
            ControlWidgetToggle("Watcher", isOn: driving, action: SetDriveIntent()) { isOn in
                Label(isOn ? "Watching" : "Off", systemImage: isOn ? "eye.fill" : "eye.slash")
            }
            .tint(.orange)
        }
        .displayName("Watcher Drive")
        .description("Start or end a Watcher drive.")
    }
}

struct DriveValueProvider: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { WidgetSnapshot.load().driving }
}
