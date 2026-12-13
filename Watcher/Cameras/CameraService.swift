import Foundation
import Observation
import WatcherCore

/// Keeps known cameras (OpenStreetMap / DeFlock) for about 250 km around wherever you are, on the phone, and warns
/// before one during a drive. Tiles you haven't been near for 30 days are deleted; tiles in use refresh weekly.
@MainActor
@Observable
final class CameraService {
    private(set) var index = CameraIndex()
    private(set) var map = CameraMap()
    private(set) var busy = false
    private(set) var lastProblem: String?
    private(set) var lastUpdate: Date?
    /// Cameras you muted and the latest warnings (Settings → Known cameras → Muted cameras).
    private(set) var mutes = CameraMutes()

    @ObservationIgnored private let dir: URL
    /// Outside `dir`, so "Delete camera list" keeps your mutes.
    @ObservationIgnored private let mutesURL: URL
    @ObservationIgnored private let log = Log("Cameras")
    @ObservationIgnored private var lastPlanAt: (point: GeoPoint, time: Date)?
    @ObservationIgnored private var retryAfter: Date = .distantPast
    @ObservationIgnored private var preferredServer = 0
    /// Camera id -> when it was announced; not again for 10 minutes.
    @ObservationIgnored private var announced: [Int64: Date] = [:]
    /// Cameras passed within 100 m this drive (for the raw recording: what the dongle heard there).
    @ObservationIgnored private var passed: Set<Int64> = []
    @ObservationIgnored private var lastFix: GeoPoint?
    /// Demo mode only: made-up cameras on the simulated route.
    @ObservationIgnored var demoCameras: [KnownCamera] = [] { didSet { rebuildMap() } }

    init(dir: URL = DriveStore.defaultRoot().appendingPathComponent("Cameras", isDirectory: true)) {
        self.dir = dir
        mutesURL = dir.deletingLastPathComponent().appendingPathComponent("camera-mutes.json")
        load()
    }

    // MARK: keeping the list

    /// Call with every location you get (drive or not). Cheap: does real work only after moving 20 km or every hour.
    func located(_ p: GeoPoint, enabled: Bool, force: Bool = false) {
        guard enabled else { return }
        let now = Date()
        if !force, let last = lastPlanAt, last.point.distance(to: p) < 20_000, now.timeIntervalSince(last.time) < 3600 { return }
        guard !busy, force || now >= retryAfter else { return }
        lastPlanAt = (p, now)
        var idx = index
        let plan = idx.plan(around: p, now: now)
        index = idx
        if !plan.forget.isEmpty { forget(plan.forget) }
        saveIndex()
        guard !plan.download.isEmpty else { return }
        busy = true
        Task { await download(plan.download, near: p) }
    }

    private func download(_ tiles: [CameraTile], near p: GeoPoint) async {
        defer { busy = false }
        log.notice("downloading cameras for \(tiles.count) area(s) around here")
        for block in OverpassCameras.blocks(tiles) {
            guard let cams = await fetch(block) else {
                retryAfter = Date().addingTimeInterval(10 * 60)
                lastPlanAt = nil   // so the next fix after the wait tries again
                return
            }
            let now = Date()
            for t in block {
                let mine = cams.filter { CameraTile(containing: $0.point) == t }
                write(mine, tile: t)
                index.tiles[t.description] = .init(fetched: now, lastNeeded: now, count: mine.count)
            }
            saveIndex()
            rebuildMap()
            lastProblem = nil
            lastUpdate = now
            try? await Task.sleep(for: .seconds(2))   // be gentle with the free servers
        }
        log.notice("camera list ready: \(index.cameraCount) cameras in \(index.tiles.count) area(s)")
    }

    /// Up to three rounds through the servers (they're often briefly busy), 20 s then 60 s apart.
    private func fetch(_ block: [CameraTile]) async -> [KnownCamera]? {
        for (round, wait) in [0, 20, 60].enumerated() {
            if wait > 0 {
                log.notice("all camera servers busy: trying again in \(wait) s (round \(round + 1) of 3)")
                try? await Task.sleep(for: .seconds(wait))
            }
            if let cams = await fetchOnce(block) { return cams }
        }
        log.notice("camera servers still busy: next try in 10 min")
        return nil
    }

    /// No cookies or cache kept, and a whole answer must arrive within 3 minutes (a server that trickles data can't
    /// hold the download open for ever).
    @ObservationIgnored private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForResource = 180
        c.httpCookieStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// Tries each server in turn, starting with the last one that worked.
    private func fetchOnce(_ block: [CameraTile]) async -> [KnownCamera]? {
        let query = OverpassCameras.query(for: block)
        let servers = OverpassCameras.servers
        for i in 0..<servers.count {
            let n = (preferredServer + i) % servers.count
            var req = URLRequest(url: servers[n], timeoutInterval: 120)
            req.httpMethod = "POST"
            req.setValue("Watcher/0.1 (personal iPhone app)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            req.httpBody = Data(("data=" + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")).utf8)
            let started = Date()
            do {
                let (data, resp) = try await session.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { throw OverpassCameras.Failure.notData("HTTP \(status)") }
                guard data.count <= OverpassCameras.maxAnswerBytes else { throw OverpassCameras.Failure.notData("answer too big") }
                let cams = try OverpassCameras.parse(data)
                preferredServer = n
                log.notice("area \(block.map(\.description).joined(separator: ",")): \(cams.count) cameras from \(servers[n].host ?? "?") "
                           + "in \(Int(Date().timeIntervalSince(started))) s")
                return cams
            } catch {
                let why = (error as? OverpassCameras.Failure).map { if case .notData(let s) = $0 { s } else { "" } }
                    ?? error.localizedDescription
                log.notice("camera server \(servers[n].host ?? "?") failed: \(why.prefix(120))")
                lastProblem = "Camera servers busy; will try again"
            }
        }
        return nil
    }

    // MARK: warning

    struct Warning {
        var speech: String
        var cameras: [(camera: KnownCamera, distance: Double)]
        /// False: it came within `burstGap` of the last spoken warning. Saved for Review, not said aloud.
        var spoken = true
    }

    /// Warnings this close together are one stretch of road: only the first is said (Highway 99, 2026-12-07: up to
    /// 4 warnings in 8 s).
    static let burstGap: TimeInterval = 10
    private var lastSpokenAt: Date?

    /// During a drive: a warning when a camera is about 20 s of travel ahead (400 to 750 m), at most once per camera per 10 minutes.
    /// `nearby` gets every camera first passed within 100 m, for the raw recording.
    func check(_ p: GeoPoint, kinds: Set<CameraKind>, nearby: (KnownCamera, Double) -> Void) -> Warning? {
        defer { lastFix = p }
        for c in map.near(p) where !passed.contains(c.id) {
            let d = p.distance(to: c.point)
            if d <= 100 { passed.insert(c.id); nearby(c, d) }
        }
        guard !kinds.isEmpty, (p.speed ?? 0) >= CameraAhead.minSpeed, let heading = heading(at: p) else { return nil }
        let now = Date()
        announced = announced.filter { now.timeIntervalSince($0.value) < 600 }
        let ahead = CameraAhead.ahead(of: p, heading: heading, in: map, kinds: kinds, muted: mutes.ids)
        let fresh = ahead.filter { announced[$0.camera.id] == nil }
        guard !fresh.isEmpty else { return nil }
        // One warning for the whole group (an intersection often has several): mark them all said.
        for a in ahead { announced[a.camera.id] = now }
        mutes.warned(fresh.map(\.camera), at: now)
        saveMutes()
        let spoken = lastSpokenAt.map { now.timeIntervalSince($0) >= Self.burstGap } ?? true
        if spoken { lastSpokenAt = now }
        return Warning(speech: CameraAhead.speech(for: fresh.map(\.camera)), cameras: fresh, spoken: spoken)
    }

    // MARK: muting

    /// The cameras of the latest warning, if it was in the last 15 minutes.
    func lastWarning(now: Date = Date()) -> [KnownCamera] { mutes.lastWarning(now: now) }

    /// "Mute camera": the cameras of the latest warning. Returns the ones newly muted.
    @discardableResult
    func muteLastWarning() -> [KnownCamera] { mute(lastWarning()) }

    @discardableResult
    func mute(_ cams: [KnownCamera]) -> [KnownCamera] {
        let done = mutes.mute(cams, at: Date())
        if !done.isEmpty { saveMutes(); log.notice("muted \(done.count) camera(s); \(mutes.muted.count) muted in all") }
        return done
    }

    func unmute(_ ids: Set<Int64>) {
        mutes.unmute(ids)
        saveMutes()
        log.notice("unmuted \(ids.count) camera(s)")
    }

    /// "Undo camera mute": the cameras muted together most recently. Returns them.
    @discardableResult
    func undoLastMute() -> [KnownCamera] {
        let back = mutes.unmuteLast()
        if !back.isEmpty { saveMutes(); log.notice("undo: unmuted \(back.count) camera(s)") }
        return back
    }

    func unmuteAll() {
        mutes.unmute(mutes.ids)
        saveMutes()
        log.notice("unmuted all cameras")
    }

    private func saveMutes() {
        try? JSONEncoder.iso.encode(mutes).write(to: mutesURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// A new drive: everything can be announced again.
    func driveStarted() { announced = [:]; passed = []; lastFix = nil }

    private func heading(at p: GeoPoint) -> Double? {
        if let c = p.course, c >= 0 { return c }
        guard let last = lastFix, last.distance(to: p) > 5 else { return nil }
        return CameraAhead.bearing(last, p)
    }

    // MARK: files

    private var indexURL: URL { dir.appendingPathComponent("index.json") }
    private func tileURL(_ t: CameraTile) -> URL { dir.appendingPathComponent("tile-\(t.description).json") }

    private func load() {
        index = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder.iso.decode(CameraIndex.self, from: $0) } ?? CameraIndex()
        lastUpdate = index.tiles.values.map(\.fetched).max()
        mutes = (try? Data(contentsOf: mutesURL)).flatMap { try? JSONDecoder.iso.decode(CameraMutes.self, from: $0) } ?? CameraMutes()
        rebuildMap()
    }

    private func rebuildMap() {
        var m = CameraMap(demoCameras)
        for key in index.tiles.keys {
            guard let t = CameraTile(key), let data = try? Data(contentsOf: tileURL(t)),
                  let cams = try? JSONDecoder().decode([KnownCamera].self, from: data) else { continue }
            cams.forEach { m.add($0) }
        }
        map = m
    }

    private func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    }

    private func write(_ cams: [KnownCamera], tile: CameraTile) {
        ensureDir()
        try? JSONEncoder().encode(cams).write(to: tileURL(tile), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func saveIndex() {
        ensureDir()
        try? JSONEncoder.iso.encode(index).write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func forget(_ tiles: [CameraTile]) {
        for t in tiles {
            index.tiles[t.description] = nil
            try? FileManager.default.removeItem(at: tileURL(t))
        }
        log.notice("forgot cameras for \(tiles.count) area(s) not visited in 30 days")
        rebuildMap()
    }

    /// Settings → "Delete camera list".
    func deleteAll() {
        try? FileManager.default.removeItem(at: dir)
        index = CameraIndex()
        map = CameraMap()
        lastPlanAt = nil
        lastUpdate = nil
        log.notice("camera list deleted")
    }
}

private extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

private extension JSONEncoder {
    static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
}
