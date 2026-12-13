import Foundation
import Observation
import os
import UIKit
import WatcherCore

/// One drive: feeds what the dongle hears through the detection engine, schedules scans, plays alerts, updates
/// the Live Activity and saves. Everything runs on the main actor, synchronously, in arrival order.
@MainActor
@Observable
final class DriveSession {
    private(set) var record: DriveRecord
    private(set) var engine: DetectionEngine
    private(set) var track: [TrackPoint] = []
    private(set) var marks: [Mark] = []
    /// Known-camera warnings given this drive (saved with it, shown in Review).
    private(set) var cameraWarnings: [CameraWarning] = []
    private(set) var bleCount = 0
    private(set) var wifiCount = 0
    private(set) var lastAlert: (incident: Incident, at: Date)?
    private(set) var heatNote: String?
    private(set) var statusNote: String?

    private weak var model: AppModel?
    private var ticker: Task<Void, Never>?
    private var lastBLEAt: Date?
    private var wifiSentAt: Date?
    /// The id sent with the pending sweep (firmware 0.19.1+), and the last sign that it is running.
    private var wifiSentID: Int?
    private var nextScanID = 1
    private var wifiAliveAt: Date?
    private var lastWifiDone = Date.distantPast
    private var channelPlan = WiFiChannelPlan()
    private var lastStatusAt = Date.distantPast
    private var lastSaveAt = Date()
    private var lastFullSaveAt = Date()
    private var dirty = false
    private(set) var dongleLostAt: Date?
    private var stationarySince: Date?
    private var lowPower = false
    private var heatPauseUntil: Date?
    /// Back-off for asking the dongle to listen to Bluetooth again (watchdog and `ble.stop`).
    private var bleRetryAt = Date.distantPast
    private var bleRetryDelay: TimeInterval = 8
    /// The dongle stops listening when its memory runs low. Results that follow a restart don't mean it has room,
    /// so its own wait: 30 s, doubling to 120 s, back to 30 s only after 5 minutes without a memory pause.
    private var memoryPauseAt: Date?
    private var memoryPauseWait: TimeInterval = 0
    private var memoryPausesInARow = 0
    static let memoryPauseWaits: (first: TimeInterval, most: TimeInterval, clearAfter: TimeInterval) = (30, 120, 300)
    /// Saves run one after another, never overlapping or out of order.
    private var saving: Task<Void, Never>?
    /// Everything the dongle says, for tuning later (Settings → Record raw dongle data).
    private var raw: RawRecorder?
    private let log = Log("Drive")

    static let dongleGoneLimit: TimeInterval = 5 * 60
    /// Said out loud (and sent to the watch) when the dongle has been gone this long during a drive.
    static let dongleLostNotice: TimeInterval = 45
    private var announcedLost = false
    private var statusAfterConnect = false
    /// This connect follows a drop during this drive: the first status is read for why.
    private var explainDrop = false
    /// After a connect: status is asked every 2 s until the dongle reports the 6-second link time-out in force
    /// (firmware 0.19.1+), which is when WiFi sweeps are safe.
    private var awaitingSettle = false
    private var linkUpAt: Date?
    /// The dongle has been connected at least once during this drive.
    private var hadLink = false
    private var lastUptime: Int?
    private var lastBleDropped: Int?

    /// The dongle has been gone 5 minutes and the car hasn't moved in those 5 minutes either: the trip is over.
    /// Still driving, the drive goes on without it (camera warnings need only GPS) and the dongle can come back.
    func tripOverWithoutDongle(now: Date = Date()) -> Bool {
        guard let since = lastSignOfTrip else { return false }
        return now.timeIntervalSince(since) > Self.dongleGoneLimit
    }

    /// While the dongle is gone: when the car last moved, or when the dongle went, whichever is later.
    var lastSignOfTrip: Date? {
        guard let lost = dongleLostAt else { return nil }
        return max(lost, record.lastActivity ?? lost)
    }
    static let maxDrive: TimeInterval = 8 * 3600
    /// Without a dongle nothing says the car is off, so standing still this long ends the drive.
    static let camerasOnlyStopLimit: TimeInterval = 10 * 60

    init(record: DriveRecord, model: AppModel) {
        self.record = record
        self.model = model
        self.engine = DetectionEngine(matcher: model.matcher)
    }

    func restore(_ s: DriveSnapshot) {
        engine.restore(encounters: s.encounters, incidents: s.incidents, devices: s.devices)
        track = s.track
        marks = s.marks
        cameraWarnings = s.cameraWarnings
    }

    var incidents: [Incident] { engine.incidents.values.sorted { $0.start > $1.start } }
    var alertingIncidents: [Incident] { incidents.filter { $0.level > .none } }

    // MARK: lifecycle

    func begin() {
        model?.cameras.driveStarted()
        log.notice(WiFiChannelPlan.summary)
        if let model, model.settings.recordRaw, raw == nil {
            raw = RawRecorder(url: model.store.rawURL(record.id), driveStart: record.start)
        }
        model?.location.onUpdate = { [weak self] p in self?.located(p) }
        if model?.link.state.isConnected == true {
            hadLink = true
            startListening(wifiHold: 4, reconnect: false)
        } else if dongleLostAt == nil, model?.listensToDongle == true {
            dongleLostAt = Date()   // started without the dongle: the 5-minute rule applies from now
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick(Date())
                try? await Task.sleep(for: .seconds(1))
            }
        }
        saveRecordNow()   // drive.json on disk at once: if the app is ended in the next second, the drive still resumes
        saveNow(full: true)
    }

    /// Writes drive.json synchronously (the start of a drive, and when iOS is ending the app).
    func saveRecordNow() {
        do { try model?.store.saveRecordNow(record) } catch { log.error("saving the drive summary failed: \(error.localizedDescription)") }
    }

    func end(reason: String, at end: Date? = nil) {
        ticker?.cancel()
        model?.link.send(.bleScan(on: false))
        model?.link.send(.wifiStop)
        model?.location.onUpdate = nil
        model?.location.setLowPower(false)
        record.active = false
        record.end = end ?? Date()
        record.endReason = reason
        raw?.close()
        raw = nil
        log.notice("drive summary: \(Int(record.end!.timeIntervalSince(record.start))) s, \(Int(record.distanceMeters)) m, "
                   + "\(bleCount) Bluetooth results, \(engine.incidents.count) hits, \(record.alertCount) alerts")
        model?.selfTune(after: self)   // before the final save: it may label hits you marked as confirmed
        saveNow(full: true, final: true)
    }

    func linkChanged(_ s: DongleLinkState) {
        if s.isConnected {
            // A drive the dongle's connect started already began listening on this link (`begin`): not a reconnect.
            if hadLink, dongleLostAt == nil { return }
            // Back within a minute of a drop: the link is fragile (twice on 5 Dec it dropped again 2 s after a WiFi
            // sweep restarted). Bluetooth listening only for 20 s, then WiFi again.
            // (Not the first connect of a drive that started before the dongle answered.)
            let justDropped = hadLink && (dongleLostAt.map { Date().timeIntervalSince($0) < 60 } ?? false)
            let reconnect = hadLink
            hadLink = true
            dongleLostAt = nil
            startListening(wifiHold: justDropped ? 20 : 4, reconnect: reconnect)
            if announcedLost {
                announcedLost = false
                log.notice("dongle back: said so")
                model?.speaker.say("Dongle back.")
                model?.notifier.dongleNotice(title: "Dongle back", body: "Watcher is listening for police again.")
            }
        } else if dongleLostAt == nil {
            dongleLostAt = Date()
            wifiSentAt = nil
        }
    }

    /// `wifiHold`: seconds before the first WiFi sweep, so the fresh link settles first (the dongle asks iOS for a
    /// longer time-out right after connecting, and a sweep at that moment can starve the link). Firmware 0.19.1+
    /// reports when that time-out is in force; WiFi then starts without waiting out the rest of the hold.
    private func startListening(wifiHold: TimeInterval, reconnect: Bool) {
        // AppModel already said hello on connect; one is enough.
        model?.link.send(.bleScan(on: true))
        bleRetryDelay = 8
        lastBLEAt = Date()
        wifiSentAt = nil
        wifiSentID = nil
        lastWifiDone = Date().addingTimeInterval(wifiHold - 2)   // the tick waits 2 s after "done"
        lastStatusAt = .distantPast                               // ask for status at once: its counters are lost if the dongle loses power
        statusAfterConnect = true
        explainDrop = reconnect
        awaitingSettle = true
        linkUpAt = Date()
        if wifiHold > 4 { log.notice("back after a drop: WiFi scans wait until the link is settled (\(Int(wifiHold)) s at most)") }
    }

    // MARK: messages

    func flushRaw() { raw?.flush() }

    func handle(_ m: DongleMessage, line: String) {
        let now = Date()
        raw?.line(line, at: now)
        switch m {
        case .ble(let r):
            bleCount += 1
            lastBLEAt = now
            bleRetryDelay = 8
            record.lastActivity = now
            ingest(Sighting.from(r, at: now))
        case .wifi(let w):
            wifiCount += 1
            wifiAliveAt = now
            record.lastActivity = now
            ingest(Sighting.from(w, at: now))
        case .wifiProgress:
            wifiAliveAt = now
        case .wifiDone(_, _, let id):
            if let id, let mine = wifiSentID, id != mine {
                log.notice("WiFi sweep \(id) ended; still waiting for sweep \(mine)")   // an older one: ours is running
            } else {
                wifiSentAt = nil
                wifiSentID = nil
                lastWifiDone = now
            }
        case .wifiRestart(let n, let id):
            wifiAliveAt = now
            log.notice("dongle replaced WiFi sweep \(id.map(String.init) ?? "?") after \(n) network(s) with the newer one")
        case .busy(let n):
            // Its queue was full. Of what Watcher sends only a WiFi scan (or hello) can be turned away.
            let lost = wifiSentAt != nil && wifiAliveAt == nil
            log.notice("dongle was busy and turned a command away (\(n) since it started)\(lost ? ": asking for the WiFi scan again" : "")")
            if lost { wifiSentAt = nil; wifiSentID = nil }
        case .bleStopped(let why):
            // Usually "memory": give the dongle room, then ask again (the tick does it, with back-off).
            statusNote = "Dongle paused Bluetooth listening (\(why))"
            if why == "memory" {
                let w = Self.memoryPauseWaits
                if let last = memoryPauseAt, now.timeIntervalSince(last) < w.clearAfter {
                    memoryPauseWait = min(w.most, memoryPauseWait * 2)
                    memoryPausesInARow += 1
                } else {
                    memoryPauseWait = w.first
                    memoryPausesInARow = 1
                }
                memoryPauseAt = now
                bleRetryAt = now.addingTimeInterval(memoryPauseWait)
                log.notice("dongle paused Bluetooth listening (memory, \(memoryPausesInARow) in a row): asking again in \(Int(memoryPauseWait)) s")
            } else {
                log.notice("dongle paused Bluetooth listening (\(why))")
                bleRetryAt = now.addingTimeInterval(bleRetryDelay)
                bleRetryDelay = min(60, bleRetryDelay * 2)
            }
        case .heat(let h):
            heatNote = h == 0 ? nil : h == 1 ? "Dongle is warm" : h == 2 ? "Dongle too hot — paused" : "Dongle too cold — paused"
            if h >= 2 { heatPauseUntil = now.addingTimeInterval(60); wifiSentAt = nil; log.notice("\(heatNote ?? "dongle temperature"): WiFi scans paused 60 s") }
        case .status(let s):
            heatNote = s.heat == 0 ? nil : s.heat == 1 ? "Dongle is warm" : s.heat == 2 ? "Dongle too hot — paused" : "Dongle too cold — paused"
            // The count is since the dongle started: only a rise is news.
            if let before = lastBleDropped, s.bleDropped > before { statusNote = "Dongle dropped \(s.bleDropped - before) Bluetooth reports (busy)" }
            lastBleDropped = s.bleDropped
            let before = model?.lastDongleStatus
            var logged = false
            if statusAfterConnect {
                statusAfterConnect = false
                logged = true
                let restarted = lastUptime.map { s.uptime < $0 } ?? false
                log.notice("dongle status after connect: \(s.summary)\(restarted ? " (it RESTARTED since the last connect)" : "")")
                if explainDrop, let why = DongleStatus.explainDrop(before: before, after: s) { log.notice("why the dongle went away: \(why)") }
                explainDrop = false
            }
            if awaitingSettle {
                let waited = linkUpAt.map { now.timeIntervalSince($0) } ?? 0
                if let h = s.health {
                    if h.settled {
                        awaitingSettle = false
                        logged = true
                        log.notice(String(format: "link settled %.1f s after connect: interval \(h.interval) ms, time-out \(h.timeout) ms", waited))
                        lastWifiDone = min(lastWifiDone, now)   // safe now: WiFi may start in 2 s
                    } else if waited > 20 {
                        awaitingSettle = false
                        logged = true
                        log.error("link NOT settled \(Int(waited)) s after connect: time-out \(h.timeout) ms, not 6000 (cause B risk)")
                    }
                } else {
                    awaitingSettle = false   // firmware before 0.19.1 doesn't say
                }
            }
            if !logged, let before, before.watched != s.watched { log.notice("dongle status changed: \(s.summary)") }
            lastUptime = s.uptime
            model?.lastDongleStatus = s
        case .error(let e):
            statusNote = "Dongle: \(e)"
            log.notice("dongle error: \(e)")
            if e.lowercased().contains("hot") || e.lowercased().contains("heat") { heatPauseUntil = now.addingTimeInterval(60) }
            wifiSentAt = nil
        case .stoppedByButton:
            statusNote = "Scan stopped by the dongle's button"
            wifiSentAt = nil
        case .hello, .other:
            break
        }
    }

    private func ingest(_ s: Sighting) {
        guard let model else { return }
        for event in engine.ingest(s, location: model.location.latest, learning: model.learning) {
            switch event {
            case .incidentChanged(let inc):
                record.incidentCount = engine.incidents.values.filter { $0.level > .none }.count
                if inc.level > .none { model.live.update(liveState()) }
            case .alert(let d):
                guard let inc = engine.incidents[d.incidentID] else { continue }
                let isCamera = inc.categories.allSatisfy(\.isFixed)
                model.speaker.play(d, isCamera: isCamera)
                if d.level >= model.settings.minimumSoundLevel, !isCamera || model.settings.cameraChime {
                    // Police: the watch taps 3 times (2 for caution), so it can't be missed.
                    let buzzes = isCamera ? 1 : d.level >= .alert ? 3 : d.level >= .caution ? 2 : 1
                    model.notifier.alert(title: inc.level.title, body: d.speech ?? inc.headline, buzzes: buzzes)
                }
                if isCamera, !record.demo {
                    for e in engine.encounters(in: inc) { model.learning.rememberCamera(e.emitterKey, at: s.time) }
                    model.saveLearning()
                }
                record.alertCount += 1
                raw?.line("ALERT\t\(inc.level.title): \(d.speech ?? inc.headline)", at: s.time)
                lastAlert = (inc, s.time)
                model.live.update(liveState())
                model.publishWidget()
            }
        }
        record.deviceCount = engine.devices.devices.count + engine.devices.shapes.values.reduce(0) { $0 + $1.count }
        dirty = true
    }

    private func located(_ p: GeoPoint) {
        if let last = track.last, let lp = Optional(GeoPoint(latitude: last.lat, longitude: last.lon)) {
            record.distanceMeters += lp.distance(to: p)
        }
        track.append(TrackPoint(t: Date(), lat: p.latitude, lon: p.longitude, speed: p.speed))
        raw?.gps(p)
        checkCameras(p)
        checkPoliceSpots(p)
        if (p.speed ?? 0) >= 1 { record.lastActivity = Date() }
        if (p.speed ?? 0) < 1 { if stationarySince == nil { stationarySince = Date() } } else { stationarySince = nil }
        dirty = true
    }

    /// Known cameras (map): warn ahead; note in the raw recording each one passed, to see what the dongle heard there.
    private func checkCameras(_ p: GeoPoint) {
        guard let model else { return }
        let w = model.cameras.check(p, kinds: model.cameraKinds) { cam, d in
            raw?.line("CAMERA\tpassed\t\(cam.kind.rawValue)\t\(cam.id)\t\((cam.maker ?? "-").replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " "))\t\(Int(d)) m")
        }
        guard let w else { return }
        let first = w.cameras[0]
        raw?.line("CAMERA\twarned\t\(first.camera.kind.rawValue)\t\(w.cameras.map { "\($0.camera.id)" }.joined(separator: ","))\t\(Int(first.distance)) m")
        log.notice("\(w.speech) (\(Int(first.distance)) m)\(w.spoken ? "" : ": within 10 s of the last warning, not said")")
        cameraWarnings.append(CameraWarning(time: Date(), location: p, speech: w.speech,
                                            cameras: w.cameras.map(\.camera), distance: first.distance))
        record.cameraWarningCount = cameraWarnings.count
        dirty = true
        guard w.spoken else { return }
        cameraNote = w.speech
        cameraNoteAt = Date()
        model.speaker.playCameraAhead(w.speech)
        model.notifier.cameraAhead(w)
    }

    /// Police spots: once per spot per drive, as you drive towards it.
    private var warnedSpots: Set<String> = []
    private(set) var spotNote: String?
    private(set) var spotNoteAt: Date?

    private func checkPoliceSpots(_ p: GeoPoint) {
        guard let model, model.settings.hotSpotWarnings, !record.demo, let heading = p.course, heading >= 0,
              let (spot, d) = PoliceSpots.ahead(of: p, heading: heading, in: model.policeSpots),
              !warnedSpots.contains(spot.id) else { return }
        warnedSpots.insert(spot.id)
        let speech = PoliceSpots.speech(for: spot)
        log.notice("\(speech) (\(Int(d)) m)")
        raw?.line("SPOT\twarned\t\(spot.drives) drives\t\(Int(d)) m")
        spotNote = speech
        spotNoteAt = Date()
        model.speaker.playPoliceSpot(speech)
        model.notifier.policeSpotAhead(speech, distance: d)
        dirty = true
    }

    /// The last known-camera warning, shown for a minute on the Drive screen.
    private(set) var cameraNote: String?
    private(set) var cameraNoteAt: Date?

    @discardableResult
    func mark(location: GeoPoint?, unsure: Bool = false) -> UUID {
        let m = Mark(time: Date(), location: location, unsure: unsure)
        marks.append(m)
        raw?.line(unsure ? "MARK\tmaybe" : "MARK\tpolice")
        dirty = true
        saveNow(full: true)
        return m.id
    }

    func setMarkUnsure(_ unsure: Bool, mark id: UUID) {
        guard let i = marks.firstIndex(where: { $0.id == id }) else { return }
        marks[i].unsure = unsure ? true : nil
        dirty = true
        saveNow(full: true)
    }

    func setLabel(_ label: Verdict, seen: SeenVehicle?, for id: UUID) {
        engine.setLabel(label, seen: seen, for: id)
        dirty = true
    }

    // MARK: the 1-second tick: scan scheduling, watchdog, heartbeat, saving, ending

    private func tick(_ now: Date) {
        guard let model else { return }
        let link = model.link
        if link.state.isConnected {
            // Watchdog: Bluetooth adverts stopped (another app sent "away", the dongle rebooted): ask again,
            // waiting longer each time it doesn't help (8 s doubling to 60 s).
            if let b = lastBLEAt, now.timeIntervalSince(b) > 8, now >= bleRetryAt {
                log.notice("no Bluetooth results for \(Int(now.timeIntervalSince(b))) s: asking the dongle to scan again")
                link.send(.bleScan(on: true))
                bleRetryAt = now.addingTimeInterval(bleRetryDelay)
                bleRetryDelay = min(60, bleRetryDelay * 2)
            }
            // WiFi: quick scans with a 2 s gap; the channels rotate so police 5 GHz (100–165) comes round often.
            let paused = heatPauseUntil.map { $0 > now } ?? false
            if !paused {
                // A running sweep reports each channel it moves to (4 s at most on one). Silent for 12 s: it isn't
                // running (a lost command or a lost "done"). 60 s whatever it says (a full sweep takes about 26 s).
                if let sent = wifiSentAt {
                    let quiet = now.timeIntervalSince(max(sent, wifiAliveAt ?? .distantPast))
                    if quiet > 12 || now.timeIntervalSince(sent) > 60 {
                        wifiSentAt = nil
                        wifiSentID = nil
                        log.notice("WiFi scan silent for \(Int(quiet)) s, asked \(Int(now.timeIntervalSince(sent))) s ago: asking again")
                    }
                }
                if wifiSentAt == nil, now.timeIntervalSince(lastWifiDone) >= 2 {
                    // An id lets the answer be matched to this sweep (firmware 0.19.1+; older firmware isn't sent one).
                    let id: Int? = DongleProtocol.firmware(model.dongleFirmware, isAtLeast: DongleProtocol.linkHealthFirmware) ? nextScanID : nil
                    nextScanID = nextScanID % 1_000_000 + 1
                    // 8 channels a scan, rotating, so every channel comes round (see WiFiChannelPlan).
                    let home = model.homeFocusActive(at: model.location.latest)
                    if home != channelPlan.focused {
                        channelPlan.focused = home
                        log.notice(home ? "entered the home area: " + WiFiChannelPlan.focusSummary : "left the home area: " + WiFiChannelPlan.summary)
                    }
                    link.send(.wifiScanQuick(channels: channelPlan.next(), id: id))
                    wifiSentAt = now
                    wifiSentID = id
                    wifiAliveAt = nil
                }
            }
            if awaitingSettle, let up = linkUpAt, now.timeIntervalSince(up) > 24 {
                awaitingSettle = false
                log.notice("no usable status from the dongle 24 s after connect")
            }
            if now.timeIntervalSince(lastStatusAt) > (awaitingSettle ? 2 : 30) {
                link.send(.status)
                lastStatusAt = now
                model.live.update(liveState())   // refreshes the stale date
            }
        }
        engine.expire(now: now)
        // Raw recording follows the setting during a drive too.
        if model.settings.recordRaw, raw == nil {
            raw = RawRecorder(url: model.store.rawURL(record.id), driveStart: record.start)
        } else if !model.settings.recordRaw, raw != nil {
            raw?.close()
            raw = nil
        }
        raw?.flushIfDue(now)

        if let lost = dongleLostAt, !link.isDemo, !announcedLost, now.timeIntervalSince(lost) > Self.dongleLostNotice {
            announcedLost = true
            log.notice("dongle gone \(Int(now.timeIntervalSince(lost))) s: said so")
            if link.state.isPairing || link.state.failure != nil {
                // Not lost: never paired with this iPhone (or pairing failed). Typing a code is for when parked.
                model.speaker.say("The dongle isn't paired with Watcher yet. When you're parked, open Watcher.")
                model.notifier.dongleNotice(title: "Dongle not paired",
                                            body: link.state.failure ?? "When you're parked, open Watcher and type the six digits shown on the dongle's screen.")
            } else {
                model.speaker.say("Dongle lost. Watcher can't hear police.")
                model.notifier.dongleNotice(title: "Dongle lost",
                                            body: "Watcher can't hear police until it's back. Camera warnings still work. "
                                                + "If it doesn't come back in a minute, unplug the dongle and plug it in again.")
            }
        }
        if !link.isDemo, tripOverWithoutDongle(now: now) {
            model.endDrive(reason: "Dongle gone and car stopped for 5 minutes")
            return
        }
        // Cameras only (no dongle): the trip is over once the car has stood still for 10 minutes.
        if !model.listensToDongle, let still = stationarySince, now.timeIntervalSince(still) > Self.camerasOnlyStopLimit {
            model.endDrive(reason: "Stopped 10 minutes (cameras only)")
            return
        }
        if now.timeIntervalSince(record.start) > Self.maxDrive {
            model.endDrive(reason: "8-hour limit")
            return
        }
        // Parked 15 minutes with the dongle still powered: cheaper GPS until the car moves.
        let parked = stationarySince.map { now.timeIntervalSince($0) > 15 * 60 } ?? false
        if parked != lowPower { lowPower = parked; model.location.setLowPower(parked) }

        // Small files every 10 s (cheap; a killed app loses little); device list and GPS track every 3 minutes.
        if now.timeIntervalSince(lastFullSaveAt) > 180 { saveNow(full: true) }
        else if dirty, now.timeIntervalSince(lastSaveAt) > 10 { saveNow() }
    }

    func saveSoon() { dirty = true }

    // MARK: saving

    private func protectedWindows() -> [ClosedRange<Date>] {
        engine.incidents.values.map { $0.start.addingTimeInterval(-60)...$0.end.addingTimeInterval(60) }
            + marks.map(SelfTuning.window)   // 3 minutes before a mark: people mark after the car has passed
    }

    /// `full`: also the device list and GPS track (bigger files), after the privacy trim. `final`: the drive is over:
    /// trim everything, and ask iOS for time to finish writing even if the app is about to be suspended.
    private func saveNow(full: Bool = false, final: Bool = false) {
        guard let model else { return }
        lastSaveAt = Date()
        dirty = false
        var devices = engine.devices
        if full {
            lastFullSaveAt = Date()
            // Privacy trim of devices quiet for 4 minutes (all of them at the end), outside incident/mark windows.
            // 4 minutes, so a mark made up to 3 minutes after the car passed still finds what was heard.
            devices.trim(before: final ? .distantFuture : Date().addingTimeInterval(-240), protecting: protectedWindows(),
                         key: AppModel.cachedTrimKey)
            engine.replaceDevices(devices)
        }
        let snap = DriveSnapshot(record: record, encounters: Array(engine.encounters.values),
                                 incidents: Array(engine.incidents.values), devices: devices, track: track, marks: marks,
                                 cameraWarnings: cameraWarnings)
        let store = model.store
        let previous = saving
        let background = final ? UIApplication.shared.beginBackgroundTask(withName: "Save drive") : .invalid
        saving = Task {
            await previous?.value
            do { if full { try await store.save(snap) } else { try await store.saveCore(snap) } }
            catch { Log("Drive").error("saving the drive failed: \(error.localizedDescription)") }
            if final {
                // A finished drive is readable only while the iPhone is unlocked (its summary aside).
                let lock = await store.lockState(snap.record.id)
                let phone = UIApplication.shared.isProtectedDataAvailable ? "unlocked" : "locked"
                if lock.open > 0 {
                    Log("Drive").error("finished drive: \(lock.open) file(s) not locked yet (iPhone \(phone)); Watcher tries again when it's opened")
                } else if lock.locked > 0 {
                    Log("Drive").notice("finished drive: \(lock.locked) file(s) locked (iPhone \(phone))")
                }
            }
            if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        }
    }

    // MARK: Live Activity

    func liveState() -> WatcherActivityAttributes.ContentState {
        let recent = alertingIncidents.first
        let level = recent.map { $0.end > Date().addingTimeInterval(-120) ? $0.level : .none } ?? .none
        let headline: String
        let detail: String
        if let recent, level > .none {
            headline = recent.headline
            let encs = engine.encounters(in: recent)
            let peak = encs.map(\.peakRSSI).max() ?? -100
            detail = "\(DetectionEngine.distanceWord(peak).capitalized) · \(encs.count) device\(encs.count == 1 ? "" : "s")"
        } else {
            headline = "Watching"
            if model?.listensToDongle == false { detail = "Camera warnings only" }
            else { detail = model?.link.state.isConnected == true ? "Nothing nearby" : "Dongle not connected" }
        }
        return .init(level: level.rawValue, headline: headline, detail: detail, hitCount: record.alertCount)
    }
}
