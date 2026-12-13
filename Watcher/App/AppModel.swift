import AVFoundation
import CryptoKit
import Foundation
import Observation
import os
import Security
import UIKit
import WatcherCore
import WidgetKit

/// User settings, kept in UserDefaults.
struct AppSettings: Codable, Equatable {
    var voice = true
    var minimumSoundLevel: AlertLevel = .info
    var cameraChime = true
    var autoStartWithDongle = true
    var demoMode = false
    var keepDays = 30
    /// Save everything the dongle says on each drive (raw.tsv), so drives can be replayed when tuning the rules.
    var recordRaw = true
    /// Keep known cameras (OpenStreetMap / DeFlock) around where you are and warn before them.
    var knownCameras = true
    var warnPlateReaders = true
    var warnRedLightSpeed = true
    /// The spoken voice (AVSpeechSynthesisVoice identifier), Apple's or an app's like Piper TTS; nil = iPhone default.
    var voiceID: String?
    /// Alerts also as notifications, which iOS sends to Apple Watch while the iPhone is locked.
    var notifications = true
    /// Which tone each kind of alert plays, and how loud.
    var sounds = AlertSounds()
    /// Off: no dongle, camera warnings only (from the map and GPS). Nothing about the dongle is said or shown.
    var useDongle = true
    /// Learn new rules from your police marks after each drive (self-tuning).
    var autoLearn = true
    /// Explain learned rules in plain words with Apple Intelligence, when the iPhone has it.
    var aiExplanations = true
    /// Home-area focus: near home, WiFi scans stay on the channels local police gear uses (more often there).
    var homeFocus = false
    /// The middle of the home area (latitude and longitude only). Stays on this iPhone.
    var homeCenter: GeoPoint?
    var homeRadiusMiles = 10
    /// Warn before places where police were heard or marked on 2 or more drives.
    var hotSpotWarnings = true

    var homeRadiusMeters: Double { Double(homeRadiusMiles) * 1609.34 }

    static let key = "watcher.settings"

    init() {}

    /// Missing keys keep their defaults, so adding a setting never resets the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        voice = try c.decodeIfPresent(Bool.self, forKey: .voice) ?? d.voice
        minimumSoundLevel = try c.decodeIfPresent(AlertLevel.self, forKey: .minimumSoundLevel) ?? d.minimumSoundLevel
        cameraChime = try c.decodeIfPresent(Bool.self, forKey: .cameraChime) ?? d.cameraChime
        autoStartWithDongle = try c.decodeIfPresent(Bool.self, forKey: .autoStartWithDongle) ?? d.autoStartWithDongle
        demoMode = try c.decodeIfPresent(Bool.self, forKey: .demoMode) ?? d.demoMode
        keepDays = try c.decodeIfPresent(Int.self, forKey: .keepDays) ?? d.keepDays
        recordRaw = try c.decodeIfPresent(Bool.self, forKey: .recordRaw) ?? d.recordRaw
        knownCameras = try c.decodeIfPresent(Bool.self, forKey: .knownCameras) ?? d.knownCameras
        warnPlateReaders = try c.decodeIfPresent(Bool.self, forKey: .warnPlateReaders) ?? d.warnPlateReaders
        warnRedLightSpeed = try c.decodeIfPresent(Bool.self, forKey: .warnRedLightSpeed) ?? d.warnRedLightSpeed
        voiceID = try c.decodeIfPresent(String.self, forKey: .voiceID)
        notifications = try c.decodeIfPresent(Bool.self, forKey: .notifications) ?? d.notifications
        sounds = try c.decodeIfPresent(AlertSounds.self, forKey: .sounds) ?? d.sounds
        useDongle = try c.decodeIfPresent(Bool.self, forKey: .useDongle) ?? d.useDongle
        autoLearn = try c.decodeIfPresent(Bool.self, forKey: .autoLearn) ?? d.autoLearn
        aiExplanations = try c.decodeIfPresent(Bool.self, forKey: .aiExplanations) ?? d.aiExplanations
        homeFocus = try c.decodeIfPresent(Bool.self, forKey: .homeFocus) ?? d.homeFocus
        homeCenter = try c.decodeIfPresent(GeoPoint.self, forKey: .homeCenter)
        homeRadiusMiles = try c.decodeIfPresent(Int.self, forKey: .homeRadiusMiles) ?? d.homeRadiusMiles
        hotSpotWarnings = try c.decodeIfPresent(Bool.self, forKey: .hotSpotWarnings) ?? d.hotSpotWarnings
    }

    /// Inside the home area, with the focus on.
    func inHomeArea(_ p: GeoPoint?) -> Bool {
        guard homeFocus, let c = homeCenter, let p else { return false }
        return p.distance(to: c) <= homeRadiusMeters
    }

    static func load() -> AppSettings {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? AppSettings()
    }

    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// Why a drive started.
enum DriveOrigin: String, Codable {
    case button, intent, dongle, resumed
}

/// The one model behind the app. Created synchronously by the AppDelegate at launch (also on a background
/// relaunch for Bluetooth, when no view appears), so the Bluetooth central and its restore ID exist from the start.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    let store = DriveStore(root: DriveStore.defaultRoot())
    let speaker = AlertSpeaker()
    let cameras = CameraService()
    let live = LiveActivityController()
    let notifier = AlertNotifier()
    /// The built-in rules, plus the enabled rules learned from your marks (rebuilt when those change).
    var matcher = SignatureMatcher(catalog: AppModel.bundledCatalog)
    static let bundledCatalog = SignatureCatalog.bundled()
    /// "Watcher learned …" after a drive, shown on the Drive screen until dismissed.
    var learnedNote: String?

    var settings = AppSettings.load() {
        didSet {
            settings.save(); applySettings()
            if settings.knownCameras, !oldValue.knownCameras { updateCameras() }
            if settings.notifications, !oldValue.notifications { Task { await notifier.requestPermission() } }
            if settings.useDongle != oldValue.useDongle, session == nil {
                if settings.useDongle { armAutoStart() } else { link.disconnect() }
            }
        }
    }
    var learning = LearningState()
    private(set) var link: DongleLink
    private(set) var linkState: DongleLinkState = .idle
    private(set) var location: LocationSource
    private(set) var session: DriveSession?
    private(set) var drives: [DriveRecord] = []
    /// Places that alert drive after drive, offered as known spots in Review.
    private(set) var spotSuggestions: [SpotSuggestion] = []
    /// Places where police were heard or marked on 2+ drives (Settings → Police spots).
    private(set) var policeSpots: [PoliceSpot] = []
    private(set) var dongleName: String?
    private(set) var dongleFirmware: String?
    /// The dongle's last `status`, kept across drives: the next one after a drop is read against it.
    @ObservationIgnored var lastDongleStatus: DongleStatus?
    /// Lines arrived that Watcher didn't ask for: probably Priv8Scout is also connected.
    private(set) var otherAppNoticed = false
    var message: String?

    let isSimulator: Bool
    private let log = Log("App")
    private var launched = false
    /// False until launch has loaded learning and dealt with any drive left active. Starts asked for before
    /// then (a Bluetooth relaunch, the Start intent) wait in `pendingStart`.
    private var ready = false
    private var pendingStart: DriveOrigin?

    private init() {
        #if targetEnvironment(simulator)
        isSimulator = true
        #else
        isSimulator = false
        #endif
        let args = ProcessInfo.processInfo.arguments
        let demo = isSimulator || args.contains("-WatcherDemo") || AppSettings.load().demoMode
        let speed = args.firstIndex(of: "-WatcherDemoSpeed").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 1
        link = demo ? ReplayDongleLink(speed: speed) : BLEDongleLink()
        location = demo ? DemoLocationSource() : LocationTracker()
        link.onEvent = { [weak self] e in self?.handle(e) }
        location.onDeparture = { [weak self] in self?.leftDriveEnd() }
        location.onFix = { [weak self] p in self?.cameraFix(p) }
        if demo { cameras.demoCameras = [Self.demoCamera] }
        applySettings()
    }

    var isDemo: Bool { link.isDemo }

    func applySettings() {
        speaker.settings = .init(voice: settings.voice, minimumLevel: settings.minimumSoundLevel, cameraChime: settings.cameraChime,
                                 voiceID: settings.voiceID, sounds: settings.sounds)
        notifier.enabled = settings.notifications
    }

    /// Called once from `didFinishLaunching`.
    func didLaunch() {
        guard !launched else { return }
        launched = true
        notifier.setUp()
        if settings.notifications { Task { await notifier.requestPermission() } }
        excludeFromBackup()
        removeOldExports()
        let info = Bundle.main.infoDictionary
        log.notice("launch: version \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?")), "
                   + "iOS \(ProcessInfo.processInfo.operatingSystemVersionString), "
                   + "\(isDemo ? "demo" : "real dongle"), auto-start \(settings.autoStartWithDongle ? "on" : "off"), "
                   + "location \(location.authorizationText), dongle released \(dongleReleasedAt?.formatted() ?? "no")")
        let rules = matcher.catalog.signatures.count
        if rules == 0 {
            log.error("NO detection rules loaded: Watcher can't spot anything")
            message = "Watcher's detection rules didn't load. Reinstall the app."
        } else {
            log.notice("detection rules: \(rules)")
        }
        let appVoices = AVSpeechSynthesisVoice.speechVoices().filter { !$0.identifier.hasPrefix("com.apple.") }
        log.notice("voice: \(speaker.chosenVoice?.name ?? "iPhone default"); voices from apps: "
                   + (appVoices.isEmpty ? "none" : appVoices.map { "\($0.name) [\($0.language)]" }.joined(separator: ", ")))
        Task {
            learning = await store.loadLearning()
            rebuildMatcher()
            await pruneOldDrives()
            let orphans = await store.removeOrphans()
            if orphans > 0 { log.notice("removed \(orphans) unsaved drive folder(s) left by an earlier app end") }
            await refreshDrives()
            // Any drive still marked active was interrupted (the app was stopped or killed). Resume the newest if
            // it was busy a moment ago; close the rest at the time they last heard anything.
            let active = drives.filter { $0.active && $0.demo == isDemo }.sorted { $0.start > $1.start }
            for (i, d) in active.enumerated() {
                let last = d.lastActivity ?? d.start
                if i == 0, Date().timeIntervalSince(last) < DriveSession.dongleGoneLimit,
                   Date().timeIntervalSince(d.start) < DriveSession.maxDrive {
                    log.notice("found an active drive from \(d.start.formatted()), last heard \(Int(Date().timeIntervalSince(last))) s ago: resuming")
                    await resume(d)
                } else {
                    log.notice("closing interrupted drive from \(d.start.formatted())")
                    var r = d
                    r.active = false
                    r.end = last
                    r.endReason = "Interrupted (the app was stopped)"
                    try? await store.saveRecord(r)
                }
            }
            await refreshDrives()
            ready = true
            log.notice("ready")
            publishWidget()
            if let origin = pendingStart, session == nil { pendingStart = nil; startDrive(origin: origin) }
            armAutoStart()
            if settings.knownCameras { location.requestOneFix() }
            if ProcessInfo.processInfo.arguments.contains("-WatcherAutoStart") { startDrive(origin: .button) }
            await lockFinishedDrives()   // last: the first time it has every old drive to lock, and a drive start mustn't wait
            await countOldDrivesForSelfTuning()
            await refreshPoliceSpots()
        }
    }

    // MARK: dongle events

    private func handle(_ e: DongleLinkEvent) {
        switch e {
        case .state(let s):
            if s != linkState { log.notice("dongle: \(s.title)") }
            // Pairing needs the person: if Watcher isn't on screen (a drive that started by itself), ask for them.
            if s.isPairing, !linkState.isPairing, UIApplication.shared.applicationState != .active { notifier.pairingNeeded() }
            linkState = s
            defer { session?.linkChanged(s); publishWidget() }   // after the new-trip check below, which reads dongleLostAt
            if s.isConnected {
                link.send(.hello)
                // The dongle was gone long enough that this is a new trip: close the old drive where it stopped.
                if let old = session, old.tripOverWithoutDongle(), let last = old.lastSignOfTrip {
                    endDrive(reason: "Dongle gone 5+ minutes", at: last, release: false)   // a new drive starts right away
                }
                if session == nil, settings.autoStartWithDongle, settings.useDongle, !isDemo { startDrive(origin: .dongle) }
            }
        case .message(let m, let line):
            if case .hello(let h) = m {
                if dongleName != h.name || dongleFirmware != h.firmware { log.notice("dongle hello: \(h.name), firmware \(h.firmware)") }
                dongleName = h.name; dongleFirmware = h.firmware
            }
            // WiFi results nobody asked for: another app is scanning. Not the last results of a drive that just ended.
            if let session { session.handle(m, line: line) } else if case .wifi = m, !releasing {
                if !otherAppNoticed { log.notice("WiFi results with no drive running: another app is using the dongle") }
                otherAppNoticed = true
            }
        }
    }

    // MARK: drives

    func connectDongle() { link.connect() }

    /// Settings → "Pair a different dongle" (not during a drive).
    func pairDifferentDongle() {
        guard session == nil else { return }
        link.forgetDongle()
        dongleName = nil; dongleFirmware = nil; lastDongleStatus = nil
        link.connect()
    }

    func startDrive(origin: DriveOrigin) {
        log.notice("start drive asked (\(origin.rawValue))")
        guard ready else { pendingStart = origin; log.notice("not ready yet: start held until launch finishes"); return }
        guard session == nil else { log.notice("a drive is already running"); return }
        let s = DriveSession(record: DriveRecord(start: Date(), demo: isDemo), model: self)
        session = s
        if dongleReleasedAt != nil { dongleReleasedAt = nil; location.cancelDepartureWatch() }
        otherAppNoticed = false
        if settings.useDongle || isDemo { link.connect() }
        location.start()
        live.start(startedAt: s.record.start)
        s.begin()
        publishWidget()
        log.notice("drive started (\(origin.rawValue))")
    }

    private func resume(_ record: DriveRecord) async {
        guard session == nil, let snap = try? await store.load(record.id) else { return }
        guard session == nil else { return }   // something started a drive while we were loading
        let s = DriveSession(record: record, model: self)
        s.restore(snap)
        session = s
        if settings.useDongle || isDemo { link.connect() }
        location.start()
        live.resumeOrStart(startedAt: record.start)
        s.begin()
        publishWidget()
        log.notice("drive resumed")
    }

    /// `release`: let go of the dongle so another app (Priv8Scout) can use it. Off only when a new drive follows.
    func endDrive(reason: String, at end: Date? = nil, release: Bool = true) {
        guard let s = session else { log.notice("end drive asked (\(reason)), but no drive is running"); return }
        log.notice("drive ended: \(reason)\(release ? "" : ", keeping the dongle")")
        session = nil
        s.end(reason: reason, at: end)
        if release { releaseDongle() }
        location.stop()
        live.end()
        publishWidget()   // at once, so the Control Center toggle reads "off" when it asks
        Task {
            try? await Task.sleep(for: .seconds(1))   // let the final save land first
            await refreshDrives()
            publishWidget()
            await refreshPoliceSpots()
        }
    }

    // MARK: sharing the dongle

    /// When the last drive ended and Watcher let go of the dongle; nil once a drive starts or the car drives off.
    private var dongleReleasedAt: Date? {
        get { UserDefaults.standard.object(forKey: "dongle.releasedAt") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "dongle.releasedAt") }
    }

    /// After a drive, disconnect so other apps can use the dongle, and don't take it back on our own until the car
    /// has left this place (about 200 m): that's the next drive. Starting a drive by hand, widget, Control Center or
    /// Shortcut connects at once as usual.
    /// True between a drive's end and the disconnect, while the dongle may still send results Watcher asked for.
    private var releasing = false

    private func releaseDongle() {
        releasing = true
        if !isDemo {
            dongleReleasedAt = Date()
            if let p = location.latest, location.canWatchDeparture {
                location.watchDeparture(from: p)
                log.notice("watching for the car to leave this place (200 m)")
            } else {
                log.notice("no departure watch (location \(location.authorizationText)): auto-start returns when Watcher is opened 15+ min from now")
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))   // let "stop scanning" reach the dongle first
            guard let self else { return }
            self.releasing = false
            guard self.session == nil else { return }
            self.link.disconnect()
            self.log.notice("dongle released")
        }
    }

    /// Auto-start: leave a connect waiting (it costs nothing and never times out); when the car powers the dongle,
    /// iOS completes it, relaunching Watcher if needed, and a drive starts. Not while the dongle is released.
    private func armAutoStart() {
        guard session == nil, settings.autoStartWithDongle, settings.useDongle, !isDemo else { return }
        if dongleReleasedAt != nil {
            log.notice("auto-start waits: dongle released after the last drive")
            location.resumeDepartureWatch()
            return
        }
        log.notice("auto-start armed: waiting for the dongle")
        link.connect()
    }

    private func leftDriveEnd() {
        guard dongleReleasedAt != nil else { return }
        log.notice("left the place the last drive ended: auto-start armed")
        dongleReleasedAt = nil
        armAutoStart()
    }

    // MARK: widget

    private var lastWidget: WidgetSnapshot?

    /// Write what the home-screen and Lock Screen widgets show, and ask iOS to redraw them — only when something
    /// visible changed (widget reloads from the background are budgeted).
    func publishWidget() {
        var snap = WidgetSnapshot.empty
        snap.dongleConnected = linkState.isConnected
        snap.camerasOnly = !listensToDongle
        if let s = session {
            let last = s.alertingIncidents.first
            snap.driving = true
            snap.driveStart = s.record.start
            snap.alertCount = s.record.alertCount
            snap.hitCount = s.alertingIncidents.count
            snap.lastHeadline = last?.headline
            snap.lastLevel = last?.level.rawValue ?? 0
            snap.lastHitAt = last?.end
        } else if let d = drives.first(where: { !$0.active }) {
            snap.alertCount = d.alertCount
            snap.hitCount = d.incidentCount
            snap.lastDriveEnd = d.end ?? d.start
            snap.lastDriveMiles = d.distanceMeters / 1609.344
        }
        var compare = snap
        compare.updated = lastWidget?.updated ?? .distantPast
        guard compare != lastWidget else { return }
        snap.updated = Date()
        lastWidget = snap
        snap.save()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.widgetKind)
        ControlCenter.shared.reloadControls(ofKind: WidgetSnapshot.controlKind)
    }

    /// Returns the new mark's id, so the Drive screen can offer "Not sure" right after.
    @discardableResult
    func markPolice(unsure: Bool = false) -> UUID? {
        session?.mark(location: location.latest, unsure: unsure)
    }

    /// The Drive screen's "Not sure" right after a mark (the drive is still running, so self-tuning hasn't run yet).
    func setRunningMarkUnsure(_ unsure: Bool, mark id: UUID) {
        session?.setMarkUnsure(unsure, mark: id)
    }

    /// A dongle has been paired with this iPhone at some point (cameras-only users never see pairing steps).
    var knowsADongle: Bool { BLEDongleLink.hasRememberedDongle }

    /// Listening to a dongle on drives: the setting, or always in demo mode (its replay is the dongle).
    var listensToDongle: Bool { settings.useDongle || isDemo }

    func refreshDrives() async { drives = await store.drives() }

    func deleteDrive(_ id: UUID) async {
        try? await store.delete(id)
        await refreshDrives()
    }

    /// Finished drives are readable only while the iPhone is unlocked. This catches drives saved before that rule
    /// and anything that couldn't be locked when its drive ended.
    private func lockFinishedDrives() async {
        let n = await store.lockFinishedDrives()
        if n.locked > 0 { log.notice("locked \(n.locked) file(s) of finished drives") }
        if n.failed > 0 { log.error("couldn't lock \(n.failed) file(s) of finished drives; trying again when Watcher is opened") }
    }

    private func pruneOldDrives() async {
        let cutoff = Date().addingTimeInterval(-Double(settings.keepDays) * 86_400)
        for d in await store.drives() where !d.active && d.start < cutoff { try? await store.delete(d.id) }
    }

    // MARK: labels

    /// Verdict an incident of a saved (or the running) drive; updates learning and re-saves the drive's incidents.
    /// `seen`: what it really was (fire truck…), saved with the label for tuning; only with `.falseAlarm`.
    func label(_ label: Verdict, seen: SeenVehicle? = nil, incident: Incident, in snapshot: DriveSnapshot) async -> DriveSnapshot {
        var snap = snapshot
        var engine = DetectionEngine(matcher: matcher)
        engine.restore(encounters: snap.encounters, incidents: snap.incidents, devices: snap.devices)
        // A demo drive is a made-up scene: its labels are kept on the drive but teach nothing.
        if !snap.record.demo {
            let emitters = engine.learningEmitters(incident)
            learning.apply(label, previous: incident.label, incidentID: incident.id,
                           signatureIDs: engine.scoringSignatures(incident), emitters: emitters,
                           location: incident.location, categories: incident.categories, at: Date(), seen: seen)
        }
        if let i = snap.incidents.firstIndex(where: { $0.id == incident.id }) {
            snap.incidents[i].label = label
            snap.incidents[i].seen = seen
        }
        session?.setLabel(label, seen: seen, for: incident.id)
        applyTurnDown()
        if !snap.record.demo { try? await store.saveLearning(learning) }
        if session?.record.id == snap.record.id { session?.saveSoon() } else { try? await store.saveIncidents(snap.incidents, drive: snap.record.id) }
        await refreshSuggestions()
        if session?.record.id != snap.record.id { await refreshPoliceSpots() }   // confirmed hits unlock home area focus
        return snap
    }

    // MARK: known-spot suggestions

    func refreshSuggestions() async {
        var hits: [DriveHits] = []
        for d in drives where !d.active && d.demo == isDemo {
            if let h = await store.loadHits(d.id) { hits.append(h) }
        }
        spotSuggestions = KnownSpots.suggest(hits, learning: learning)
    }

    // MARK: police spots

    /// Rebuilds the police spots from the saved drives (and what was kept from deleted ones).
    func refreshPoliceSpots() async {
        guard !isDemo else { policeSpots = []; return }
        var hits: [DriveHits] = []
        for d in drives where !d.active && !d.demo {
            if let h = await store.loadHits(d.id) { hits.append(h) }   // nil while locked: kept ones still count
        }
        learning.policeSightings = PoliceSpots.merge(kept: learning.policeSightings ?? [], onDisk: hits, now: Date())
        policeSpots = PoliceSpots.spots(learning.policeSightings ?? [], muted: learning.mutedPoliceSpots ?? [])
        saveLearning()
    }

    // MARK: home area focus

    /// Confirmed police hits inside the home area so far, and on how many drives (nil: no home set).
    var homeFocusProgress: (hits: Int, drives: Int)? {
        guard let c = settings.homeCenter else { return nil }
        return PoliceSpots.confirmedHits(learning.policeSightings ?? [], near: c, within: settings.homeRadiusMeters)
    }

    /// Enough is known about the local police gear (5 confirmed hits on 2 or more drives) to focus on it.
    var homeFocusReady: Bool {
        guard let c = settings.homeCenter else { return false }
        return PoliceSpots.homeFocusReady(learning.policeSightings ?? [], near: c, within: settings.homeRadiusMeters)
    }

    /// Focus the WiFi scans here: switched on, inside the home area and unlocked.
    func homeFocusActive(at p: GeoPoint?) -> Bool { homeFocusReady && settings.inHomeArea(p) }

    func mutePoliceSpot(_ s: PoliceSpot) {
        learning.mutedPoliceSpots = (learning.mutedPoliceSpots ?? []) + [s.center]
        policeSpots.removeAll { $0.id == s.id }
        saveLearning()
    }

    func unmutePoliceSpots() async {
        learning.mutedPoliceSpots = nil
        await refreshPoliceSpots()
    }

    func acceptSpot(_ s: SpotSuggestion) {
        learning.quietSpot(s, at: Date())
        spotSuggestions.removeAll { $0.id == s.id }
        saveLearning()
    }

    func dismissSpot(_ s: SpotSuggestion) {
        learning.dismissSpot(s)
        spotSuggestions.removeAll { $0.id == s.id }
        saveLearning()
    }

    // MARK: tuning export

    /// One zip of everything Watcher saved (every drive in full detail, raw recordings, labels and learning), for
    /// tuning the rules on a Mac. Not privacy-reduced.
    func exportAllForTuning() async -> URL? {
        session?.flushRaw()
        let root = DriveStore.defaultRoot()
        let name = "watcher-tuning-\(Date().formatted(.iso8601.year().month().day())).zip"
        return await Task.detached {
            var result: URL?
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: root, options: .forUploading, error: &error) { zip in
                let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                try? FileManager.default.removeItem(at: out)
                if (try? FileManager.default.copyItem(at: zip, to: out)) != nil {
                    DriveStore.lockExport(out)
                    result = out
                }
            }
            return result
        }.value
    }

    func saveLearning() {
        guard ready else { return }   // never overwrite learning.json before it has been loaded
        let l = learning
        Task { try? await store.saveLearning(l) }
    }

    /// The app came to the foreground: finish anything a background start couldn't do.
    func becameActive() {
        log.notice("app opened\(session == nil ? "" : " (drive running)")")
        // Without "Always" location there's no departure watch: re-arm auto-start when Watcher is opened 15+ minutes
        // after the last drive ended.
        if session == nil, let r = dongleReleasedAt, !location.canWatchDeparture, Date().timeIntervalSince(r) > 15 * 60 {
            leftDriveEnd()
        }
        if session == nil, ready, settings.knownCameras { location.requestOneFix() }   // a new city: get its cameras
        if ready { Task { await lockFinishedDrives() } }
        guard session != nil else { return }
        live.ensureStarted()
        location.start()
    }

    // MARK: known cameras

    private var forceCameraUpdate = false

    private func cameraFix(_ p: GeoPoint) {
        cameras.located(p, enabled: settings.knownCameras, force: forceCameraUpdate)
        forceCameraUpdate = false
    }

    /// Settings → "Update now".
    func updateCameras() {
        forceCameraUpdate = true
        if session != nil, let p = location.latest { cameraFix(p) } else { location.requestOneFix() }
    }

    var cameraKinds: Set<CameraKind> {
        guard settings.knownCameras else { return [] }
        var k = Set<CameraKind>()
        if settings.warnPlateReaders { k.insert(.plateReader) }
        if settings.warnRedLightSpeed { k.formUnion([.redLight, .speed]) }
        return k
    }

    /// Demo mode: a made-up Flock camera about 1 km along the simulated drive, facing the oncoming car.
    static let demoCamera = KnownCamera(id: -1, lat: DemoLocationSource.origin.latitude,
                                        lon: DemoLocationSource.origin.longitude + 0.012, kind: .plateReader,
                                        maker: "Flock Safety", directions: [270])

    // MARK: privacy

    private func excludeFromBackup() {
        var url = DriveStore.defaultRoot()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Files made for the share sheet (drive exports, raw copies, the tuning zip) hold full detail and are left in the
    /// temporary folder once shared: remove them at the next launch.
    private func removeOldExports() {
        let tmp = FileManager.default.temporaryDirectory
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for name in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where name.hasPrefix("watcher-") {
                try? fm.removeItem(at: tmp.appendingPathComponent(name))
            }
        }
    }

    /// The key that hashes other people's device addresses in the privacy trim. Kept in the Keychain, readable
    /// after the first unlock (the phone is locked in the car), never synced.
    nonisolated static let cachedTrimKey: SymmetricKey = trimKey()

    nonisolated static func trimKey() -> SymmetricKey {
        let account = "watcher.trim-key"
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                    kSecReturnData as String: true]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data { return SymmetricKey(data: d) }
        let key = SymmetricKey(size: .bits256)
        // Only create (and store) a key when there truly is none; any other failure uses a throwaway key for this
        // run rather than replacing the stored one.
        guard status == errSecItemNotFound else { return key }
        let data = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
                                  kSecValueData as String: data,
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(add as CFDictionary, nil)
        return key
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        DebugLog.shared.installCrashCapture()
        let why = (launchOptions ?? [:]).keys.map(\.rawValue).sorted()
        Log("App").notice("---- launched" + (why.isEmpty ? "" : " by iOS for: \(why.joined(separator: ", "))"))
        MainActor.assumeIsolated { AppModel.shared.didLaunch() }
        return true
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) { Log("App").notice("memory warning") }
    func applicationWillTerminate(_ application: UIApplication) {
        DebugLog.shared.writeNow("App", "terminating" + (MainActor.assumeIsolated { AppModel.shared.session } == nil ? "" : " (drive running: saved)"))
        // The drive's regular saves are async and won't run now: write its summary so the next launch resumes it.
        MainActor.assumeIsolated { AppModel.shared.session?.saveRecordNow() }
    }
}
