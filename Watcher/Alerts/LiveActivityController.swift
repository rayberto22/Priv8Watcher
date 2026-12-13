import ActivityKit
import Foundation
import Observation
import os

/// The drive's Live Activity: Lock Screen, Dynamic Island and the CarPlay Dashboard (iOS 26, no CarPlay
/// entitlement needed). Updates are coalesced through one task so they can't land out of order, and carry a stale
/// date so a stopped app shows as stale rather than "all clear".
@MainActor
@Observable
final class LiveActivityController {
    private var activity: Activity<WatcherActivityAttributes>?
    private var pending: WatcherActivityAttributes.ContentState?
    private var last: WatcherActivityAttributes.ContentState?
    private var updater: Task<Void, Never>?
    private var lastSent = Date.distantPast
    private var waiting: Task<Void, Never>?
    private(set) var problem: String?
    private var startedAt: Date?

    var isRunning: Bool { activity != nil }
    private let log = Log("LiveActivity")

    private static let initial = WatcherActivityAttributes.ContentState(level: 0, headline: "Watching", detail: "Starting…", hitCount: 0)

    func start(startedAt: Date) {
        self.startedAt = startedAt
        guard activity == nil else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            problem = "Live Activities are off for Watcher (Settings → Watcher)"
            return
        }
        do {
            activity = try Activity.request(attributes: WatcherActivityAttributes(startedAt: startedAt),
                                            content: .init(state: Self.initial, staleDate: Date().addingTimeInterval(120)))
            problem = nil
        } catch {
            // From the background (a Shortcuts automation with the phone locked) this can fail; the drive runs anyway.
            problem = "Live Activity couldn't start: \(error.localizedDescription)"
            log.error("request failed: \(error.localizedDescription)")
        }
    }

    /// After a relaunch, pick up the activity the earlier process started, or start one.
    func resumeOrStart(startedAt: Date) {
        self.startedAt = startedAt
        if let existing = Activity<WatcherActivityAttributes>.activities.first(where: { $0.activityState == .active }) {
            activity = existing
        } else {
            start(startedAt: startedAt)
        }
    }

    /// The app came to the foreground during a drive: start the activity if the background start failed.
    func ensureStarted() {
        if activity == nil, let startedAt { start(startedAt: startedAt) }
        if let last { update(last) }
    }

    func update(_ state: WatcherActivityAttributes.ContentState) {
        pending = state
        // A change of level never waits behind the 10-second throttle.
        if state.level != last?.level { waiting?.cancel() }
        guard updater == nil else { return }
        updater = Task { [weak self] in
            while let self, let next = self.pending {
                // At most every 10 s unless the level changed.
                if next.level == self.last?.level {
                    let wait = max(0, 10 - Date().timeIntervalSince(self.lastSent))
                    if wait > 0 {
                        let w = Task { _ = try? await Task.sleep(for: .seconds(wait)) }
                        self.waiting = w
                        await w.value
                        self.waiting = nil
                    }
                }
                guard let state = self.pending else { continue }
                self.pending = nil
                await self.activity?.update(.init(state: state, staleDate: Date().addingTimeInterval(120)))
                self.last = state
                self.lastSent = Date()
            }
            self?.updater = nil
        }
    }

    func end() {
        startedAt = nil
        waiting?.cancel()
        updater?.cancel()
        updater = nil
        let a = activity
        activity = nil
        let final = WatcherActivityAttributes.ContentState(level: 0, headline: "Drive ended", detail: "", hitCount: last?.hitCount ?? 0)
        Task { await a?.end(.init(state: final, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(60))) }
        // Also clear any left over from a crashed process.
        for other in Activity<WatcherActivityAttributes>.activities where other.id != a?.id {
            Task { await other.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
