import CarPlay
import Foundation
import WatcherCore

/// CarPlay screen for Watcher (Driving Task category). **Not active yet**: it needs Apple to grant
/// `com.apple.developer.carplay-driving-task`, and Xcode 27 can't run CarPlay without it. The code is compiled in
/// every build so it stays correct. To switch it on once Apple approves (see docs/CARPLAY.md):
///   1. add the entitlement to a Watcher.entitlements file and set CODE_SIGN_ENTITLEMENTS;
///   2. add the CPTemplateApplicationSceneSessionRoleApplication scene to Config/Watcher-Info.plist;
///   3. test with Device Hub → CarPlay Simulator and the iPhone connected.
/// Driving-task rules respected here: list + detail only (depth 2), ≤ 12 rows, refreshed at most every 10 s.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private let list = CPListTemplate(title: "Watcher", sections: [])
    private var refresher: Task<Void, Never>?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController) {
        interfaceController = controller
        controller.setRootTemplate(list, animated: false, completion: nil)
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController controller: CPInterfaceController) {
        refresher?.cancel()
        interfaceController = nil
    }

    private func refresh() {
        let model = AppModel.shared
        let header: CPListItem
        if let s = model.session {
            header = CPListItem(text: "Listening", detailText: "\(s.record.alertCount) alerts this drive")
        } else {
            header = CPListItem(text: "Not running", detailText: "Start a drive from the phone before moving")
        }
        let incidents = model.session?.alertingIncidents.prefix(max(1, CPListTemplate.maximumItemCount - 1)) ?? []
        let rows: [CPListItem] = incidents.map { inc in
            let item = CPListItem(text: inc.headline, detailText: "\(inc.level.title) · \(inc.start.formatted(date: .omitted, time: .shortened))")
            item.handler = { [weak self] _, done in
                self?.showDetail(inc)
                done()
            }
            return item
        }
        list.updateSections([CPListSection(items: [header] + rows)])
    }

    private func showDetail(_ inc: Incident) {
        let items = [
            CPInformationItem(title: "What", detail: inc.headline),
            CPInformationItem(title: "Level", detail: inc.level.title),
            CPInformationItem(title: "When", detail: inc.start.formatted(date: .omitted, time: .standard)),
            CPInformationItem(title: "Note", detail: "Possible, not proof."),
        ]
        let t = CPInformationTemplate(title: "Hit", layout: .leading, items: items, actions: [])
        interfaceController?.pushTemplate(t, animated: true, completion: nil)
    }

    /// For a tier-4 alert while CarPlay is showing Watcher.
    func showAlert(_ text: String) {
        let alert = CPAlertTemplate(titleVariants: [text], actions: [CPAlertAction(title: "OK", style: .cancel) { [weak self] _ in
            self?.interfaceController?.dismissTemplate(animated: true, completion: nil)
        }])
        interfaceController?.presentTemplate(alert, animated: true, completion: nil)
    }
}
