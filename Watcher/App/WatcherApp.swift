import SwiftUI
import WatcherCore

@main
struct WatcherApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(AppModel.shared)
                .tint(.orange)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { AppModel.shared.becameActive() }
            if phase == .background { Log("App").notice("went to the background") }
        }
    }
}

struct RootView: View {
    @State private var tab = RootView.initialTab

    static var initialTab: Int {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-WatcherScreen"), args.indices.contains(i + 1) else { return 0 }
        return ["drive": 0, "review": 1, "signatures": 2, "settings": 3][args[i + 1]] ?? 0
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Drive", systemImage: "car", value: 0) { NavigationStack { DriveView() } }
            Tab("Review", systemImage: "checklist", value: 1) { NavigationStack { HistoryView() } }
            Tab("Signatures", systemImage: "antenna.radiowaves.left.and.right", value: 2) { NavigationStack { SignaturesView() } }
            Tab("Settings", systemImage: "gearshape", value: 3) { NavigationStack { SettingsView() } }
        }
    }
}

extension AlertLevel {
    var color: Color {
        switch self {
        case .none: return .gray
        case .info: return .blue
        case .caution: return .orange
        case .alert: return .red
        }
    }
}

extension Incident {
    /// The most serious kind of device in the scene, for its icon.
    var mainCategory: SignatureCategory? {
        let order: [SignatureCategory] = [.vehicle, .bodyCam, .policeVideo, .axon, .camera, .router, .radio]
        return order.first { categories.contains($0) }
    }
}

extension SignatureCategory {
    var title: String {
        switch self {
        case .vehicle: return "Vehicle gear"
        case .bodyCam: return "Body camera"
        case .axon: return "Axon"
        case .policeVideo: return "Police video"
        case .router: return "Fleet router"
        case .radio: return "Radio"
        case .camera: return "Camera / sensor"
        }
    }

    var symbol: String {
        switch self {
        case .vehicle: return "car.side"
        case .bodyCam: return "person.crop.rectangle"
        case .axon: return "bolt.shield"
        case .policeVideo: return "video"
        case .router: return "wifi.router"
        case .radio: return "antenna.radiowaves.left.and.right"
        case .camera: return "camera.metering.center.weighted"
        }
    }
}
