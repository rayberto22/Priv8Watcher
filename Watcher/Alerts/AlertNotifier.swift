import Foundation
import UserNotifications
import WatcherCore

/// Alerts also as iPhone notifications, so they reach Apple Watch: iOS sends an iPhone's notifications to the watch
/// while the iPhone is locked and the watch is on your wrist. A camera warning carries "Mute camera"; the "Camera muted"
/// notification that follows carries "Undo". Both buttons work on the watch (the iPhone app does the work, in the background).
@MainActor
final class AlertNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let cameraCategory = "camera-ahead"
    static let mutedCategory = "camera-muted"
    static let muteAction = "mute-camera"
    static let undoAction = "undo-mute"

    /// Settings → Sound → "Show alerts on Apple Watch".
    var enabled = true
    private(set) var allowed: Bool?

    private let center = UNUserNotificationCenter.current()
    private let log = Log("Notify")

    /// At launch, before `didFinishLaunching` returns: a button tapped on the watch may be what launched the app.
    func setUp() {
        center.delegate = self
        let mute = UNNotificationAction(identifier: Self.muteAction, title: "Mute camera", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "speaker.slash"))
        let undo = UNNotificationAction(identifier: Self.undoAction, title: "Undo", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "arrow.uturn.backward"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.cameraCategory, actions: [mute], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.mutedCategory, actions: [undo], intentIdentifiers: []),
        ])
    }

    /// Asks once (iOS shows its prompt the first time only).
    func requestPermission() async {
        do {
            allowed = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            allowed = false
            log.error("notification permission: \(error.localizedDescription)")
        }
        log.notice("notifications \(allowed == true ? "allowed" : "not allowed")")
    }

    // MARK: posting

    /// A known camera ahead (map), with "Mute camera".
    func cameraAhead(_ w: CameraService.Warning) {
        guard enabled else { return }
        let cams = w.cameras.map(\.camera)
        let c = UNMutableNotificationContent()
        c.title = w.speech
        let distance = Measurement(value: w.cameras[0].distance, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
        c.body = "About \(distance) ahead. Not there anymore, or you don't care? Mute it."
        c.categoryIdentifier = Self.cameraCategory
        c.userInfo = ["cameras": (try? JSONEncoder().encode(cams)) ?? Data()]
        post(c, id: "camera-" + cams.map { "\($0.id)" }.joined(separator: "-"))
    }

    func policeSpotAhead(_ speech: String, distance: Double) {
        guard enabled else { return }
        let c = UNMutableNotificationContent()
        c.title = "Police spot ahead"
        let d = Measurement(value: distance, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
        c.body = "About \(d) ahead. \(speech.replacingOccurrences(of: "Police spot ahead. ", with: ""))"
        post(c, id: "police-spot")
    }

    /// Settings → "Test on Apple Watch": in 10 s (time to lock the iPhone) a pretend police alert that taps 3 times,
    /// then in 20 s a pretend camera warning with Mute camera. Its buttons change nothing.
    func test() {
        let police = UNMutableNotificationContent()
        police.title = "Alert (test)"
        police.body = "This is a test police alert: your watch should tap 3 times."
        post(police, id: "alert-test", after: 10)
        repeatBuzz(police, id: "alert-test", times: 3, startingAfter: 10)
        let c = UNMutableNotificationContent()
        c.title = "Flock camera ahead (test)"
        c.body = "This is a test. Try Mute camera, then Undo. Nothing is changed."
        c.categoryIdentifier = Self.cameraCategory
        let pretend = KnownCamera(id: 0, lat: 0, lon: 0, kind: .plateReader, maker: "Flock Safety")
        c.userInfo = ["cameras": (try? JSONEncoder().encode([pretend])) ?? Data(), "test": true]
        post(c, id: "camera-test", after: 20)
        log.notice("test notifications in 10 and 20 s")
    }

    /// A police alert from the dongle (no buttons). `buzzes` > 1 sends quick repeats so the watch taps that many
    /// times (one notification is one tap); the repeats are taken out of Notification Center right after.
    func alert(title: String, body: String, buzzes: Int = 1) {
        guard enabled else { return }
        let id = "alert-\(UUID().uuidString)"
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        post(c, id: id)
        repeatBuzz(c, id: id, times: buzzes)
    }

    /// Seconds between the watch taps of one police alert.
    static let buzzGap: TimeInterval = 2.5

    private func repeatBuzz(_ c: UNMutableNotificationContent, id: String, times: Int, startingAfter start: TimeInterval = 0) {
        guard times > 1 else { return }
        let extras = (1..<times).map { "\(id)-buzz\($0)" }
        for (i, extra) in extras.enumerated() {
            post(c, id: extra, after: start + Self.buzzGap * Double(i + 1))
        }
        let center = center
        Task {
            try? await Task.sleep(for: .seconds(start + Self.buzzGap * Double(times) + 2))
            center.removeDeliveredNotifications(withIdentifiers: extras)
        }
    }

    /// The dongle isn't paired with this iPhone yet and Watcher isn't on screen to say so.
    func pairingNeeded() {
        guard enabled else { return }
        let c = UNMutableNotificationContent()
        c.title = "Pair the dongle with Watcher"
        c.body = "Open Watcher, then type the six digits shown on the dongle's screen. You only do this once."
        post(c, id: "dongle-pairing")
    }

    /// The dongle stopped answering (or came back) during a drive.
    func dongleNotice(title: String, body: String) {
        guard enabled else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        post(c, id: "dongle-notice")
    }

    private func post(_ c: UNMutableNotificationContent, id: String, after seconds: TimeInterval? = nil) {
        c.sound = .default
        c.threadIdentifier = "watcher-alerts"
        c.interruptionLevel = .timeSensitive   // so the Driving Focus lets it through
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        let req = UNNotificationRequest(identifier: id, content: c, trigger: trigger)
        Task {
            do { try await center.add(req) } catch { log.error("couldn't post a notification: \(error.localizedDescription)") }
        }
    }

    // MARK: buttons

    // The completion-handler forms, each handler called on the main thread: UIKit requires it. (The async forms
    // finished off the main thread and crashed the app when a notification or its button was tapped.)

    /// On screen, the app already showed and said it: keep it in Notification Center only.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let done = MainThreadCallback(completionHandler)
        DispatchQueue.main.async { done.call([.list]) }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = response.notification.request.identifier
        let data = response.notification.request.content.userInfo["cameras"] as? Data
        let cams = data.flatMap { try? JSONDecoder().decode([KnownCamera].self, from: $0) } ?? []
        let test = response.notification.request.content.userInfo["test"] as? Bool ?? false
        let done = MainThreadCallback { (_: Void) in completionHandler() }
        Task { @MainActor in
            await self.handle(action, cameras: cams, notificationID: id, test: test)
            done.call(())
        }
    }

    private func handle(_ action: String, cameras cams: [KnownCamera], notificationID: String, test: Bool) async {
        guard !cams.isEmpty else { return }
        let extra: [String: Any] = test ? ["test": true] : [:]
        let service = AppModel.shared.cameras
        switch action {
        case Self.muteAction:
            let newly = test ? cams : service.mute(cams)
            log.notice("mute button\(test ? " (test)" : ""): \(newly.count) camera(s) muted")
            center.removeDeliveredNotifications(withIdentifiers: [notificationID])
            let c = UNMutableNotificationContent()
            c.title = "Camera muted"
            c.body = "Watcher won't warn for \(CameraWords.that(cams)) again. Changed your mind? Tap Undo."
            c.categoryIdentifier = Self.mutedCategory
            c.userInfo = extra.merging(["cameras": (try? JSONEncoder().encode(cams)) ?? Data()]) { a, _ in a }
            c.threadIdentifier = "watcher-alerts"
            let req = UNNotificationRequest(identifier: "muted-" + notificationID, content: c, trigger: nil)
            try? await center.add(req)
        case Self.undoAction:
            if !test { service.unmute(Set(cams.map(\.id))) }
            log.notice("undo button\(test ? " (test)" : ""): \(cams.count) camera(s) unmuted")
            center.removeDeliveredNotifications(withIdentifiers: [notificationID])
            let c = UNMutableNotificationContent()
            c.title = "Camera warnings back on"
            c.body = "Watcher will warn for \(CameraWords.that(cams)) again."
            c.threadIdentifier = "watcher-alerts"
            try? await center.add(UNNotificationRequest(identifier: "unmuted-" + notificationID, content: c, trigger: nil))
        default:
            break   // tapped the notification itself: iOS opens the app
        }
    }
}

/// Carries a UIKit completion handler to the main thread, where it is called (and only there).
private struct MainThreadCallback<T>: @unchecked Sendable {
    let f: (T) -> Void
    init(_ f: @escaping (T) -> Void) { self.f = f }
    /// Call only on the main thread (both callers are).
    func call(_ v: T) { f(v) }
}
