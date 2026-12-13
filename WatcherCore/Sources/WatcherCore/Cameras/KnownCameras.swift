import Foundation

// Known fixed cameras (Flock and other plate readers, red-light and speed cameras) from OpenStreetMap, where DeFlock
// volunteers map them. Kept on the phone in 1° x 1° tiles around where you are, so warnings work without signal.

public enum CameraKind: String, Codable, Sendable, CaseIterable {
    case plateReader, redLight, speed
}

public struct KnownCamera: Codable, Sendable, Equatable, Identifiable {
    /// The OpenStreetMap node id.
    public var id: Int64
    public var lat: Double
    public var lon: Double
    public var kind: CameraKind
    /// "Flock Safety", "Motorola Solutions"... when mapped.
    public var maker: String?
    /// Compass directions the camera faces (0 = north); empty when not mapped.
    public var directions: [Double]

    public init(id: Int64, lat: Double, lon: Double, kind: CameraKind, maker: String? = nil, directions: [Double] = []) {
        self.id = id; self.lat = lat; self.lon = lon; self.kind = kind; self.maker = maker; self.directions = directions
    }

    public var point: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }
    public var isFlock: Bool { maker?.localizedCaseInsensitiveContains("flock") == true }

    /// What to call it out loud.
    public var spokenName: String {
        switch kind {
        case .plateReader: return isFlock ? "Flock camera" : "plate camera"
        case .redLight: return "red-light camera"
        case .speed: return "speed camera"
        }
    }
}

// MARK: tiles

/// A 1° x 1° square named by its south-west corner.
public struct CameraTile: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public var lat: Int
    public var lon: Int
    public init(lat: Int, lon: Int) { self.lat = lat; self.lon = lon }
    public init(containing p: GeoPoint) { lat = Int(floor(p.latitude)); lon = Int(floor(p.longitude)) }

    public var description: String { "\(lat)_\(lon)" }
    public init?(_ s: String) {
        let parts = s.split(separator: "_").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        lat = parts[0]; lon = parts[1]
    }
    public static func < (a: CameraTile, b: CameraTile) -> Bool { (a.lat, a.lon) < (b.lat, b.lon) }

    var center: GeoPoint { GeoPoint(latitude: Double(lat) + 0.5, longitude: Double(lon) + 0.5) }

    /// The point of this tile nearest to `p` (good enough at these sizes, away from the poles and the date line).
    func nearestPoint(to p: GeoPoint) -> GeoPoint {
        GeoPoint(latitude: min(max(p.latitude, Double(lat)), Double(lat + 1)),
                 longitude: min(max(p.longitude, Double(lon)), Double(lon + 1)))
    }

    /// Every tile that comes within `radius` metres of `p`.
    public static func around(_ p: GeoPoint, radius: Double) -> Set<CameraTile> {
        let dLat = radius / 111_000
        let dLon = radius / (111_000 * max(0.1, cos(p.latitude * .pi / 180)))
        var out = Set<CameraTile>()
        for la in Int(floor(p.latitude - dLat))...Int(floor(p.latitude + dLat)) {
            for lo in Int(floor(p.longitude - dLon))...Int(floor(p.longitude + dLon)) {
                let t = CameraTile(lat: la, lon: lo)
                if t.nearestPoint(to: p).distance(to: p) <= radius { out.insert(t) }
            }
        }
        return out
    }
}

/// What's on the phone: when each tile was downloaded and when you were last near it.
public struct CameraIndex: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var fetched: Date
        public var lastNeeded: Date
        public var count: Int
        public init(fetched: Date, lastNeeded: Date, count: Int) { self.fetched = fetched; self.lastNeeded = lastNeeded; self.count = count }
    }
    public var tiles: [String: Entry] = [:]
    public init() {}

    /// Download again after a week; forget a tile when you haven't been near it for 30 days.
    public static let refreshAfter: TimeInterval = 7 * 86_400
    public static let forgetAfter: TimeInterval = 30 * 86_400
    /// How far around you to keep: a long day trip (190 km) stays inside it.
    public static let radius: Double = 250_000

    public struct Plan: Equatable, Sendable {
        /// Missing or out of date, nearest first.
        public var download: [CameraTile]
        public var forget: [CameraTile]
    }

    /// Marks the tiles around `p` as needed now and says what to download and what to forget.
    public mutating func plan(around p: GeoPoint, now: Date, radius: Double = CameraIndex.radius) -> Plan {
        let needed = CameraTile.around(p, radius: radius)
        for t in needed { tiles[t.description]?.lastNeeded = now }
        let download = needed.filter { t in
            guard let e = tiles[t.description] else { return true }
            return now.timeIntervalSince(e.fetched) > Self.refreshAfter
        }.sorted { $0.nearestPoint(to: p).distance(to: p) < $1.nearestPoint(to: p).distance(to: p) }
        let forget = tiles.compactMap { k, e in
            now.timeIntervalSince(e.lastNeeded) > Self.forgetAfter ? CameraTile(k) : nil
        }.sorted()
        return Plan(download: download, forget: forget)
    }

    public var cameraCount: Int { tiles.values.reduce(0) { $0 + $1.count } }
    public var oldestFetch: Date? { tiles.values.map(\.fetched).min() }
}

// MARK: downloading (Overpass, the OpenStreetMap query service)

public enum OverpassCameras {
    /// Public Overpass servers, tried in turn when one is busy or broken. No servers in Russia (owner's choice).
    public static let servers = [
        URL(string: "https://overpass-api.de/api/interpreter")!,
        URL(string: "https://overpass.openstreetmap.fr/api/interpreter")!,
        URL(string: "https://overpass.kumi.systems/api/interpreter")!,
        URL(string: "https://overpass.private.coffee/api/interpreter")!,
    ]

    /// Groups tiles into blocks of at most 2 x 2 (one request each), keeping the nearest-first order of their first tile.
    public static func blocks(_ tiles: [CameraTile]) -> [[CameraTile]] {
        var seen: [CameraTile: Int] = [:]   // block corner -> index in out
        var out: [[CameraTile]] = []
        for t in tiles {
            let corner = CameraTile(lat: Int(floor(Double(t.lat) / 2)) * 2, lon: Int(floor(Double(t.lon) / 2)) * 2)
            if let i = seen[corner] { out[i].append(t) } else { seen[corner] = out.count; out.append([t]) }
        }
        return out
    }

    /// One query for the box around these tiles.
    public static func query(for tiles: [CameraTile]) -> String {
        let s = tiles.map(\.lat).min()!, w = tiles.map(\.lon).min()!
        let n = tiles.map(\.lat).max()! + 1, e = tiles.map(\.lon).max()! + 1
        return """
        [out:json][timeout:90][bbox:\(s),\(w),\(n),\(e)];
        (
          node["surveillance:type"="ALPR"];
          node["highway"~"^(speed_camera|red_light_camera)$"];
          node["enforcement"~"^(traffic_signals|maxspeed)$"];
        );
        out body qt;
        """
    }

    public enum Failure: Error, Equatable { case notData(String) }

    /// Far more than any 2° x 2° box really holds (the whole 250 km around home is under 3,000).
    public static let maxCameras = 50_000
    public static let maxAnswerBytes = 20_000_000

    /// Reads an Overpass JSON answer. Throws when it isn't one (some servers send an HTML error page with status 200).
    public static func parse(_ data: Data) throws -> [KnownCamera] {
        struct Answer: Decodable {
            struct Element: Decodable { var type: String; var id: Int64; var lat: Double?; var lon: Double?; var tags: [String: String]? }
            var elements: [Element]
            var remark: String?
        }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw Failure.notData(String(decoding: data.prefix(200), as: UTF8.self))
        }
        // A query that ran out of time or memory still answers, with a remark and partial data: don't keep that.
        if let r = a.remark, r.contains("runtime error") { throw Failure.notData(r) }
        return a.elements.prefix(maxCameras).compactMap { e in
            guard e.type == "node", let lat = e.lat, let lon = e.lon, let tags = e.tags, let kind = kind(of: tags) else { return nil }
            // A place off the globe would crash the tile arithmetic: not a camera.
            guard (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else { return nil }
            let dir = tags["direction"] ?? tags["camera:direction"] ?? ""
            // The maker is text anyone can edit on the map: one short line, no control characters.
            let maker = (tags["manufacturer"] ?? tags["brand"]).map {
                String($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(60))
            }
            return KnownCamera(id: e.id, lat: lat, lon: lon, kind: kind, maker: maker, directions: Array(directions(dir).prefix(8)))
        }
    }

    static func kind(of t: [String: String]) -> CameraKind? {
        if t["surveillance:type"] == "ALPR" { return .plateReader }
        let text = ((t["note"] ?? "") + " " + (t["description"] ?? "")).lowercased()
        if t["highway"] == "red_light_camera" || t["enforcement"] == "traffic_signals" || text.contains("red light") { return .redLight }
        if t["highway"] == "speed_camera" || t["enforcement"] == "maxspeed" { return .speed }
        return nil
    }

    private static let cardinal: [String: Double] = [
        "N": 0, "NNE": 22.5, "NE": 45, "ENE": 67.5, "E": 90, "ESE": 112.5, "SE": 135, "SSE": 157.5,
        "S": 180, "SSW": 202.5, "SW": 225, "WSW": 247.5, "W": 270, "WNW": 292.5, "NW": 315, "NNW": 337.5,
    ]

    /// "90", "90;270", "NE", "45-135" (a range: its middle). Anything else is ignored.
    public static func directions(_ s: String) -> [Double] {
        s.split(separator: ";").compactMap { part in
            let p = part.trimmingCharacters(in: .whitespaces).uppercased()
            if let d = Double(p) { return d.truncatingRemainder(dividingBy: 360) }
            if let d = cardinal[p] { return d }
            let r = p.split(separator: "-").compactMap { Double($0) }
            if r.count == 2 {
                let span = (r[1] - r[0] + 360).truncatingRemainder(dividingBy: 360)
                return (r[0] + span / 2).truncatingRemainder(dividingBy: 360)
            }
            return nil
        }
    }
}

// MARK: warning

/// Cameras near you, looked up fast: bucketed by about 1 km.
public struct CameraMap: Sendable {
    private var buckets: [Int64: [KnownCamera]] = [:]
    private var byID: [Int64: KnownCamera] = [:]
    public private(set) var count = 0

    public init(_ cameras: [KnownCamera] = []) { cameras.forEach { add($0) } }

    private static func key(_ lat: Double, _ lon: Double) -> Int64 {
        Int64(floor(lat * 100)) * 100_000 + Int64(floor(lon * 100))
    }

    public mutating func add(_ c: KnownCamera) {
        buckets[Self.key(c.lat, c.lon), default: []].append(c)
        byID[c.id] = c
        count += 1
    }

    /// The camera with this OpenStreetMap id, if it's in the list on the phone.
    public func camera(id: Int64) -> KnownCamera? { byID[id] }

    /// Cameras within about 1 km of `p` (the 3 x 3 buckets around it).
    public func near(_ p: GeoPoint) -> [KnownCamera] {
        let la = Int64(floor(p.latitude * 100)), lo = Int64(floor(p.longitude * 100))
        var out: [KnownCamera] = []
        for a in la - 1...la + 1 { for o in lo - 1...lo + 1 { out += buckets[a * 100_000 + o] ?? [] } }
        return out
    }
}

public enum CameraAhead {
    /// Warn at least this far before a camera.
    public static let warnDistance: Double = 400
    /// ...and at least this many seconds of travel before it: 400 m is 26 s at 35 mph but only 13 s at 70 mph.
    public static let warnSeconds: Double = 20
    /// Never further than this (the map lookup reaches about 780 m in every direction).
    public static let maxWarnDistance: Double = 750

    /// How far ahead to warn at this speed (m/s): 20 seconds of travel, between 400 and 750 m.
    public static func warnDistance(atSpeed v: Double?) -> Double {
        min(maxWarnDistance, max(warnDistance, (v ?? 0) * warnSeconds))
    }
    /// Only while moving faster than this (m/s): not in car parks.
    public static let minSpeed: Double = 4
    /// The camera must be within this many degrees of where you're heading.
    public static let aheadCone: Double = 40
    /// ...and at most this far to the side of the line you're driving along. At 640 m the cone alone allows 410 m
    /// to the side: on a freeway that took in Flock cameras on side streets and frontage roads (Highway 99,
    /// 2026-12-07: every camera the route passed within 60 m was under 120 m to the side when warned; every one it
    /// never came within 195 m of was over 185 m). A camera round a bend is warned later, once the road straightens
    /// towards it.
    public static let maxSideways: Double = 120

    /// How far `c` is to the side of the line through `p` along `heading`, in metres.
    public static func sideways(of c: GeoPoint, from p: GeoPoint, heading: Double) -> Double {
        let a = angle(bearing(p, c), heading) * .pi / 180
        return abs(sin(a)) * p.distance(to: c)
    }

    /// Compass bearing from `a` to `b`, 0-360.
    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180, Δλ = (b.longitude - a.longitude) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Smallest angle between two compass directions, 0-180.
    public static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    /// Does the camera look along your road (either way), rather than across it at a side street?
    /// Unknown direction counts as yes.
    public static func watchesYourRoad(_ c: KnownCamera, heading: Double) -> Bool {
        guard !c.directions.isEmpty else { return true }
        return c.directions.contains { d in let a = angle(d, heading); return a <= 60 || a >= 120 }
    }

    /// Cameras within the warning distance for your speed that are ahead of you and watch your road, nearest first.
    /// `muted`: camera ids you asked not to be warned about.
    public static func ahead(of p: GeoPoint, heading: Double, in map: CameraMap,
                             kinds: Set<CameraKind> = Set(CameraKind.allCases),
                             muted: Set<Int64> = []) -> [(camera: KnownCamera, distance: Double)] {
        map.near(p).compactMap { c in
            guard kinds.contains(c.kind), !muted.contains(c.id) else { return nil }
            let d = p.distance(to: c.point)
            guard d <= warnDistance(atSpeed: p.speed) else { return nil }
            // Very close: the bearing jumps around; it's already being passed, too late to warn.
            guard d > 25, angle(bearing(p, c.point), heading) <= aheadCone,
                  sideways(of: c.point, from: p, heading: heading) <= maxSideways,
                  watchesYourRoad(c, heading: heading) else { return nil }
            return (c, d)
        }.sorted { $0.distance < $1.distance }
    }

    /// "Flock camera ahead", "2 Flock cameras ahead", "Red-light camera ahead"...
    public static func speech(for cams: [KnownCamera]) -> String {
        guard let first = cams.first else { return "" }
        let same = cams.filter { $0.spokenName == first.spokenName }.count
        let name = first.spokenName
        let phrase = same > 1 ? "\(same) \(name)s ahead" : "\(name) ahead"
        return phrase.prefix(1).uppercased() + phrase.dropFirst()
    }
}

// MARK: saved with the drive

/// A known-camera warning Watcher gave during a drive, saved with the drive so Review can show it.
public struct CameraWarning: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var time: Date
    /// Where you were when warned.
    public var location: GeoPoint?
    /// What was said: "Flock camera ahead", "2 plate cameras ahead"...
    public var speech: String
    /// The cameras warned about, nearest first.
    public var cameras: [KnownCamera]
    /// Metres to the nearest one when warned.
    public var distance: Double

    public init(id: UUID = UUID(), time: Date, location: GeoPoint?, speech: String, cameras: [KnownCamera], distance: Double) {
        self.id = id; self.time = time; self.location = location; self.speech = speech; self.cameras = cameras; self.distance = distance
    }

    /// Drives from before warnings were saved: rebuilt from the raw recording's `CAMERA warned` lines, each placed at
    /// the GPS fix before it. `lookup` finds a camera by id in the list on the phone; one no longer there is put
    /// where you were, with only its kind known.
    public static func recover(fromRaw text: String, driveStart: Date, lookup: (Int64) -> KnownCamera?) -> [CameraWarning] {
        struct Fix: Decodable { var lat: Double; var lon: Double; var v: Double? }
        var last: GeoPoint?
        var out: [CameraWarning] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 3, let t = Double(f[0].trimmingCharacters(in: .whitespaces)) else { continue }
            if f[1] == "GPS", let fix = try? JSONDecoder().decode(Fix.self, from: Data(f[2].utf8)) {
                last = GeoPoint(latitude: fix.lat, longitude: fix.lon, speed: fix.v)
                continue
            }
            guard f[1] == "CAMERA", f[2] == "warned", f.count >= 6 else { continue }
            let kind = CameraKind(rawValue: String(f[3])) ?? .plateReader
            let ids = f[4].split(separator: ",").compactMap { Int64($0) }
            guard !ids.isEmpty else { continue }
            let cams = ids.map { id in
                lookup(id) ?? KnownCamera(id: id, lat: last?.latitude ?? 0, lon: last?.longitude ?? 0, kind: kind)
            }
            let d = Double(f[5].split(separator: " ").first ?? "") ?? 0
            out.append(CameraWarning(time: driveStart.addingTimeInterval(t.rounded(.down)), location: last,
                                     speech: CameraAhead.speech(for: cams), cameras: cams, distance: d))
        }
        return out
    }
}

// MARK: muting

/// Cameras you asked not to be warned about (gone, or you pass them every day), and the latest warnings, so one can
/// be muted after the drive too. Kept apart from the downloaded tiles: a refresh or "Delete camera list" keeps it.
public struct CameraMutes: Codable, Sendable, Equatable {
    public struct Muted: Codable, Sendable, Equatable, Identifiable {
        public var camera: KnownCamera
        public var mutedAt: Date
        public var id: Int64 { camera.id }
    }

    public struct Recent: Codable, Sendable, Equatable, Identifiable {
        public var camera: KnownCamera
        public var warnedAt: Date
        public var id: Int64 { camera.id }
    }

    /// Newest first.
    public private(set) var muted: [Muted] = []
    /// Newest first, one entry per camera, at most `recentLimit`.
    public private(set) var recent: [Recent] = []
    public static let recentLimit = 20
    /// How long after a warning "mute that camera" still means it.
    public static let lastWarningWindow: TimeInterval = 15 * 60

    public init() {}

    public var ids: Set<Int64> { Set(muted.map(\.id)) }
    public func isMuted(_ id: Int64) -> Bool { muted.contains { $0.id == id } }

    /// A warning was spoken for these cameras.
    public mutating func warned(_ cams: [KnownCamera], at t: Date) {
        let new = Set(cams.map(\.id))
        recent = cams.map { Recent(camera: $0, warnedAt: t) } + recent.filter { !new.contains($0.id) }
        if recent.count > Self.recentLimit { recent.removeLast(recent.count - Self.recentLimit) }
    }

    /// The cameras of the latest warning, if it was within `lastWarningWindow` of `now`.
    public func lastWarning(now: Date) -> [KnownCamera] {
        guard let t = recent.first?.warnedAt, now.timeIntervalSince(t) <= Self.lastWarningWindow else { return [] }
        return recent.filter { $0.warnedAt == t }.map(\.camera)
    }

    /// Returns the cameras that weren't muted already.
    @discardableResult
    public mutating func mute(_ cams: [KnownCamera], at t: Date) -> [KnownCamera] {
        let fresh = cams.filter { !isMuted($0.id) }
        muted = fresh.map { Muted(camera: $0, mutedAt: t) } + muted
        return fresh
    }

    public mutating func unmute(_ ids: Set<Int64>) { muted.removeAll { ids.contains($0.id) } }

    /// Undo: unmutes the cameras muted together most recently. Returns them.
    @discardableResult
    public mutating func unmuteLast() -> [KnownCamera] {
        guard let t = muted.first?.mutedAt else { return [] }
        let last = muted.filter { $0.mutedAt == t }.map(\.camera)
        unmute(Set(last.map(\.id)))
        return last
    }
}
