import Foundation

/// One drive's summary, saved as `drive.json`.
public struct DriveRecord: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var start: Date
    public var end: Date?
    /// True while the drive is running; a drive found active at launch is resumed.
    public var active: Bool
    public var distanceMeters: Double = 0
    public var incidentCount = 0
    public var alertCount = 0
    public var deviceCount = 0
    /// Made by the replay demo, not a real drive.
    public var demo = false
    public var endReason: String?
    /// Last time the drive heard the dongle or moved (saved with the drive), so a drive found "active" after a long
    /// gap is closed at the right time instead of carrying on.
    public var lastActivity: Date?
    /// Known-camera warnings given (nil: a drive from before they were counted).
    public var cameraWarningCount: Int?

    public init(id: UUID = UUID(), start: Date, demo: Bool = false) {
        self.id = id; self.start = start; self.active = true; self.demo = demo
    }
}

/// A GPS breadcrumb.
public struct TrackPoint: Sendable, Codable, Equatable {
    public var t: Date
    public var lat: Double
    public var lon: Double
    public var speed: Double?
    public init(t: Date, lat: Double, lon: Double, speed: Double?) { self.t = t; self.lat = lat; self.lon = lon; self.speed = speed }
}

/// Everything saved for one drive.
public struct DriveSnapshot: Sendable, Codable {
    public var record: DriveRecord
    public var encounters: [Encounter]
    public var incidents: [Incident]
    public var devices: DeviceLog
    public var track: [TrackPoint]
    public var marks: [Mark]
    /// Known-camera warnings given during the drive.
    public var cameraWarnings: [CameraWarning]

    public init(record: DriveRecord, encounters: [Encounter], incidents: [Incident], devices: DeviceLog, track: [TrackPoint],
                marks: [Mark] = [], cameraWarnings: [CameraWarning] = []) {
        self.record = record; self.encounters = encounters; self.incidents = incidents; self.devices = devices
        self.track = track; self.marks = marks; self.cameraWarnings = cameraWarnings
    }
}

/// How strongly iOS locks one of a drive's files.
public enum DriveFileLock: Sendable, Equatable {
    /// Readable any time after the iPhone's first unlock since it was turned on: a running drive saves with the
    /// phone locked in the car.
    case afterFirstUnlock
    /// Readable only while the iPhone is unlocked (iOS "complete unless open": it can still be *created* while
    /// locked, which is how a drive usually ends).
    case whileUnlocked
}

/// Reads and writes drives and the learning state under one folder (Application Support/Watcher on the phone).
/// Files are written atomically. A running drive's files are protected "until first unlock" so it keeps saving with
/// the phone locked in the car. Once a drive is finished its track, hits, devices, marks and raw recording are
/// raised to "only while unlocked"; its small summary (`drive.json`: times, distance, counts) stays readable so the
/// drive list, clean-up and the next drive's start work on a locked phone.
public actor DriveStore {
    public let root: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(root: URL) {
        self.root = root
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        encoder = e
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        decoder = d
    }

    public static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Watcher", isDirectory: true)
    }

    private var drivesDir: URL { root.appendingPathComponent("Drives", isDirectory: true) }
    private func dir(_ id: UUID) -> URL { drivesDir.appendingPathComponent(id.uuidString, isDirectory: true) }

    private func ensure(_ url: URL) throws {
        var attrs: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: attrs)
    }

    /// The lock for a file of a drive: everything but the summary is locked harder once the drive is finished.
    public static func lock(forFile name: String, finished: Bool) -> DriveFileLock {
        finished && name != "drive.json" ? .whileUnlocked : .afterFirstUnlock
    }

    private func write<T: Encodable>(_ value: T, to url: URL, finished: Bool = false) throws {
        let data = try encoder.encode(value)
        #if os(iOS)
        if Self.lock(forFile: url.lastPathComponent, finished: finished) == .whileUnlocked {
            // If the stronger lock can't be applied right now, keep the save: `lockFinishedDrives` raises it later.
            if (try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])) != nil { return }
        }
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private func record(in d: URL) -> DriveRecord? {
        (try? Data(contentsOf: d.appendingPathComponent("drive.json"))).flatMap { try? decoder.decode(DriveRecord.self, from: $0) }
    }

    // MARK: locking finished drives

    /// How many of a drive's files (the summary aside) are locked "only while unlocked", and how many are not.
    /// Both are 0 where iOS file protection doesn't exist (the simulator, a Mac).
    public func lockState(_ id: UUID) -> (locked: Int, open: Int) {
        var locked = 0, open = 0
        #if os(iOS)
        for f in lockable(in: dir(id)) {
            guard let now = protection(of: f) else { continue }
            if Self.isLocked(now) { locked += 1 } else { open += 1 }
        }
        #endif
        return (locked, open)
    }

    /// Raises the files of every finished drive to "only while unlocked": drives saved before this existed, a raw
    /// recording (written while its drive ran), and anything an earlier try couldn't lock. Cheap when there is
    /// nothing to do. Returns how many files it locked and how many it couldn't.
    @discardableResult
    public func lockFinishedDrives() -> (locked: Int, failed: Int) {
        var locked = 0, failed = 0
        #if os(iOS)
        let dirs = (try? FileManager.default.contentsOfDirectory(at: drivesDir, includingPropertiesForKeys: nil)) ?? []
        for d in dirs {
            guard let r = record(in: d), !r.active else { continue }
            let n = lockFiles(in: d)
            locked += n.locked; failed += n.failed
        }
        #endif
        return (locked, failed)
    }

    #if os(iOS)
    private static func isLocked(_ p: FileProtectionType) -> Bool { p == .completeUnlessOpen || p == .complete }

    private func protection(of f: URL) -> FileProtectionType? {
        (try? FileManager.default.attributesOfItem(atPath: f.path))?[.protectionKey] as? FileProtectionType
    }

    private func lockable(in d: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? [])
            .filter { Self.lock(forFile: $0.lastPathComponent, finished: true) == .whileUnlocked }
    }

    private func lockFiles(in d: URL) -> (locked: Int, failed: Int) {
        var locked = 0, failed = 0
        for f in lockable(in: d) {
            // No protection reported: this isn't a real iPhone (the simulator), nothing to do.
            guard let now = protection(of: f), !Self.isLocked(now) else { continue }
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: f.path)
            if protection(of: f).map(Self.isLocked) == true { locked += 1 } else { failed += 1 }
        }
        return (locked, failed)
    }
    #endif

    /// Writes just drive.json, at once and from any thread: used the moment a drive starts and when the app is being
    /// ended, so a drive is never left without one (the next launch would not see it and would start a second drive).
    public nonisolated func saveRecordNow(_ r: DriveRecord) throws {
        let d = root.appendingPathComponent("Drives", isDirectory: true).appendingPathComponent(r.id.uuidString, isDirectory: true)
        var attrs: [FileAttributeKey: Any] = [:]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: attrs)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        #if os(iOS)
        try e.encode(r).write(to: d.appendingPathComponent("drive.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try e.encode(r).write(to: d.appendingPathComponent("drive.json"), options: .atomic)
        #endif
    }

    /// Deletes drive folders that never got a drive.json (the app ended before the drive's first save) and haven't
    /// changed for `age` seconds. Returns how many.
    @discardableResult
    public func removeOrphans(olderThan age: TimeInterval = 600, now: Date = Date()) -> Int {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: drivesDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var n = 0
        for d in dirs where !fm.fileExists(atPath: d.appendingPathComponent("drive.json").path) {
            let changed = (try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let raw = (try? fm.attributesOfItem(atPath: d.appendingPathComponent("raw.tsv").path)[.modificationDate] as? Date) ?? nil
            guard now.timeIntervalSince(max(changed, raw ?? .distantPast)) > age else { continue }
            if (try? fm.removeItem(at: d)) != nil { n += 1 }
        }
        return n
    }

    /// Everything about a drive. The save that finishes a drive (`record.active` false) also locks it harder,
    /// its raw recording included.
    public func save(_ s: DriveSnapshot) throws {
        let d = dir(s.record.id)
        let done = !s.record.active
        try ensure(d)
        try write(s.record, to: d.appendingPathComponent("drive.json"))
        try write(s.encounters, to: d.appendingPathComponent("encounters.json"), finished: done)
        try write(s.incidents, to: d.appendingPathComponent("incidents.json"), finished: done)
        try write(s.devices, to: d.appendingPathComponent("devices.json"), finished: done)
        try write(s.track, to: d.appendingPathComponent("track.json"), finished: done)
        try write(s.marks, to: d.appendingPathComponent("marks.json"), finished: done)
        try write(s.cameraWarnings, to: d.appendingPathComponent("cameras.json"), finished: done)
        #if os(iOS)
        if done { _ = lockFiles(in: d) }
        #endif
    }

    /// The small, frequently changing part of a drive: summary, encounters, incidents, marks.
    public func saveCore(_ s: DriveSnapshot) throws {
        let d = dir(s.record.id)
        let done = !s.record.active
        try ensure(d)
        try write(s.record, to: d.appendingPathComponent("drive.json"))
        try write(s.encounters, to: d.appendingPathComponent("encounters.json"), finished: done)
        try write(s.incidents, to: d.appendingPathComponent("incidents.json"), finished: done)
        try write(s.marks, to: d.appendingPathComponent("marks.json"), finished: done)
        try write(s.cameraWarnings, to: d.appendingPathComponent("cameras.json"), finished: done)
    }

    public func saveRecord(_ r: DriveRecord) throws {
        let d = dir(r.id)
        try ensure(d)
        try write(r, to: d.appendingPathComponent("drive.json"))
    }

    public func saveIncidents(_ incidents: [Incident], drive: UUID) throws {
        let d = dir(drive)
        try ensure(d)
        // A label changed in Review: a finished drive's file keeps its stronger lock.
        try write(incidents, to: d.appendingPathComponent("incidents.json"), finished: record(in: d)?.active == false)
    }

    /// A mark changed in Review ("Not sure"): a finished drive's file keeps its stronger lock.
    public func saveMarks(_ marks: [Mark], drive: UUID) throws {
        let d = dir(drive)
        try ensure(d)
        try write(marks, to: d.appendingPathComponent("marks.json"), finished: record(in: d)?.active == false)
    }

    public func load(_ id: UUID) throws -> DriveSnapshot {
        let d = dir(id)
        func read<T: Decodable>(_ name: String, _ t: T.Type) throws -> T {
            try decoder.decode(T.self, from: Data(contentsOf: d.appendingPathComponent(name)))
        }
        return DriveSnapshot(
            record: try read("drive.json", DriveRecord.self),
            encounters: (try? read("encounters.json", [Encounter].self)) ?? [],
            incidents: (try? read("incidents.json", [Incident].self)) ?? [],
            devices: (try? read("devices.json", DeviceLog.self)) ?? DeviceLog(),
            track: (try? read("track.json", [TrackPoint].self)) ?? [],
            marks: (try? read("marks.json", [Mark].self)) ?? [],
            cameraWarnings: (try? read("cameras.json", [CameraWarning].self)) ?? [])
    }

    /// A finished drive from before camera warnings were saved (no cameras.json): rebuilds them once from its raw
    /// recording and saves them. Returns the warnings, empty when there is nothing to rebuild from.
    public func recoverCameraWarnings(_ id: UUID, lookup: @Sendable (Int64) -> KnownCamera?) -> [CameraWarning] {
        let d = dir(id)
        let file = d.appendingPathComponent("cameras.json")
        guard !FileManager.default.fileExists(atPath: file.path), var r = record(in: d), !r.active,
              let text = try? String(contentsOf: rawURL(id), encoding: .utf8) else { return [] }
        let warnings = CameraWarning.recover(fromRaw: text, driveStart: r.start, lookup: lookup)
        try? write(warnings, to: file, finished: true)
        r.cameraWarningCount = warnings.count
        try? write(r, to: d.appendingPathComponent("drive.json"))
        return warnings
    }

    /// Every drive, newest first.
    public func drives() -> [DriveRecord] {
        let ids = (try? FileManager.default.contentsOfDirectory(at: drivesDir, includingPropertiesForKeys: nil)) ?? []
        return ids.compactMap { url in
            (try? Data(contentsOf: url.appendingPathComponent("drive.json"))).flatMap { try? decoder.decode(DriveRecord.self, from: $0) }
        }.sorted { $0.start > $1.start }
    }

    /// Where a drive's raw dongle recording lives (it may not exist).
    public nonisolated func rawURL(_ id: UUID) -> URL {
        root.appendingPathComponent("Drives", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("raw.tsv")
    }

    /// A copy of the raw recording with a readable name, for the share sheet; nil if the drive has none.
    public func exportRaw(_ id: UUID) throws -> URL? {
        let src = rawURL(id)
        guard FileManager.default.fileExists(atPath: src.path), let r = try? load(id).record else { return nil }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("watcher-raw-\(r.start.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")).tsv")
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.copyItem(at: src, to: out)
        Self.lockExport(out)
        return out
    }

    /// Just the hits of a drive (incidents and encounters), without the bigger device list and track.
    public func loadHits(_ id: UUID) -> DriveHits? {
        let d = dir(id)
        guard let r = (try? Data(contentsOf: d.appendingPathComponent("drive.json"))).flatMap({ try? decoder.decode(DriveRecord.self, from: $0) })
        else { return nil }
        let inc = (try? Data(contentsOf: d.appendingPathComponent("incidents.json"))).flatMap { try? decoder.decode([Incident].self, from: $0) } ?? []
        let enc = (try? Data(contentsOf: d.appendingPathComponent("encounters.json"))).flatMap { try? decoder.decode([Encounter].self, from: $0) } ?? []
        let marks = (try? Data(contentsOf: d.appendingPathComponent("marks.json"))).flatMap { try? decoder.decode([Mark].self, from: $0) } ?? []
        return DriveHits(driveID: r.id, start: r.start, incidents: inc, encounters: enc, marks: marks)
    }

    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: dir(id)) }

    public func loadLearning() -> LearningState {
        (try? Data(contentsOf: root.appendingPathComponent("learning.json")))
            .flatMap { try? decoder.decode(LearningState.self, from: $0) } ?? LearningState()
    }

    public func saveLearning(_ l: LearningState) throws {
        try ensure(root)
        try write(l, to: root.appendingPathComponent("learning.json"))
    }

    /// One JSON file with everything about a drive, for the share sheet. `redacted` (the default in the app)
    /// rounds places to about 1 km and drops raw adverts and names of unmatched devices.
    public func exportFile(_ id: UUID, redacted: Bool = false) throws -> URL {
        var snap = try load(id)
        if redacted { snap = snap.redactedForExport() }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("watcher-drive\(redacted ? "" : "-full")-\(snap.record.start.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")).json")
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(snap).write(to: out, options: .atomic)
        Self.lockExport(out)
        return out
    }

    /// A file made for the share sheet holds what a finished drive holds: lock it the same way.
    public nonisolated static func lockExport(_ url: URL) {
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
        #endif
    }
}

extension DriveSnapshot {
    /// A copy safe to share: places rounded to 0.01° (~1 km), unmatched devices without names, SSIDs or raw data.
    public func redactedForExport() -> DriveSnapshot {
        func round(_ p: GeoPoint?) -> GeoPoint? {
            p.map { GeoPoint(latitude: ($0.latitude * 100).rounded() / 100, longitude: ($0.longitude * 100).rounded() / 100, speed: $0.speed) }
        }
        var s = self
        s.track = track.map { TrackPoint(t: $0.t, lat: ($0.lat * 100).rounded() / 100, lon: ($0.lon * 100).rounded() / 100, speed: $0.speed) }
        s.encounters = encounters.map { var e = $0; e.peakLocation = round(e.peakLocation); e.firstLocation = round(e.firstLocation); e.lastLocation = round(e.lastLocation); return e }
        s.incidents = incidents.map { var i = $0; i.location = round(i.location); return i }
        s.marks = marks.map { var m = $0; m.location = round(m.location); return m }
        s.cameraWarnings = cameraWarnings.map { var w = $0; w.location = round(w.location); return w }
        s.devices = devices.redactedForExport()
        return s
    }
}
