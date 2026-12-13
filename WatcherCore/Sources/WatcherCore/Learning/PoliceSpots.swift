import Foundation

// Police hot spots: places where police were heard or marked on 2 or more drives. Watcher warns as you drive
// towards one, the way it warns about known cameras, so a patrol car that sits there switched off (and so can't be
// heard) still gets a warning. Only a point and a time are kept per sighting, for 180 days, on this iPhone.

/// One time police were heard (an alerting hit) or marked (a sure mark) somewhere.
public struct PoliceSighting: Sendable, Codable, Equatable {
    public var driveID: UUID
    public var time: Date
    public var latitude: Double
    public var longitude: Double
    /// From a mark rather than a hit.
    public var marked: Bool
    /// A hit you confirmed as police (or that a sure mark confirmed). Left out of the file when not.
    public var confirmed: Bool?

    public init(driveID: UUID, time: Date, point: GeoPoint, marked: Bool, confirmed: Bool = false) {
        self.driveID = driveID; self.time = time; latitude = point.latitude; longitude = point.longitude; self.marked = marked
        self.confirmed = confirmed ? true : nil
    }

    public var point: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
    public var isConfirmed: Bool { confirmed == true }
}

public struct PoliceSpot: Sendable, Equatable, Identifiable {
    /// Geohash-7 of the centre (about 150 m).
    public var id: String
    public var center: GeoPoint
    /// On how many drives police were heard or marked here.
    public var drives: Int
    public var marks: Int
    public var lastSeen: Date
}

public enum PoliceSpots {
    /// Sightings this close together are one spot.
    public static let radius: Double = 300
    public static let minDrives = 2
    public static let keepDays: Double = 180
    /// A spot you're driving towards is warned when it's within the camera warning distance for your speed
    /// (20 s of travel, 400–750 m), within this many degrees of your heading and this far to the side.
    public static let aheadCone: Double = 40
    public static let maxSideways: Double = 200

    /// The sightings in one saved drive: hits that alerted as police (not labelled not police, mine or a known spot)
    /// and the marks you were sure of.
    public static func sightings(in h: DriveHits) -> [PoliceSighting] {
        var out: [PoliceSighting] = []
        for inc in h.incidents {
            guard inc.level > .none || inc.label == .confirmed, let p = inc.location, inc.suppressedReason == nil,
                  inc.categories.contains(where: \.isPoliceClass) else { continue }
            if let l = inc.label, l == .falseAlarm || l == .mine || l == .parked { continue }
            out.append(PoliceSighting(driveID: h.driveID, time: inc.start, point: p, marked: false,
                                      confirmed: inc.label == .confirmed))
        }
        for m in h.marks where !m.isUnsure {
            guard let p = m.location else { continue }
            out.append(PoliceSighting(driveID: h.driveID, time: m.time, point: p, marked: true))
        }
        return out
    }

    /// The drives on disk replace what was kept for them; drives deleted since keep their sightings for 180 days.
    public static func merge(kept: [PoliceSighting], onDisk: [DriveHits], now: Date) -> [PoliceSighting] {
        let ids = Set(onDisk.map(\.driveID))
        let cutoff = now.addingTimeInterval(-keepDays * 86_400)
        return (kept.filter { !ids.contains($0.driveID) } + onDisk.flatMap(sightings(in:)))
            .filter { $0.time >= cutoff }
            .sorted { $0.time < $1.time }
    }

    /// Spots with police on 2 or more drives, busiest first. `muted`: places you said not to warn about.
    public static func spots(_ sightings: [PoliceSighting], muted: [GeoPoint] = []) -> [PoliceSpot] {
        var clusters: [[PoliceSighting]] = []
        for s in sightings.sorted(by: { $0.time < $1.time }) {
            if let i = clusters.firstIndex(where: { centre($0).distance(to: s.point) <= radius }) {
                clusters[i].append(s)
            } else {
                clusters.append([s])
            }
        }
        return clusters.compactMap { c -> PoliceSpot? in
            let drives = Set(c.map(\.driveID)).count
            guard drives >= minDrives else { return nil }
            let mid = centre(c)
            guard !muted.contains(where: { $0.distance(to: mid) <= radius }) else { return nil }
            return PoliceSpot(id: Geohash.encode(latitude: mid.latitude, longitude: mid.longitude, precision: 7), center: mid,
                              drives: drives, marks: c.filter(\.marked).count, lastSeen: c.map(\.time).max() ?? .distantPast)
        }
        .sorted { ($0.drives, $0.lastSeen) > ($1.drives, $1.lastSeen) }
    }

    static func centre(_ c: [PoliceSighting]) -> GeoPoint {
        GeoPoint(latitude: c.map(\.latitude).reduce(0, +) / Double(c.count),
                 longitude: c.map(\.longitude).reduce(0, +) / Double(c.count))
    }

    /// The nearest spot you're driving towards, if one is close enough to warn about. Not while slow (car parks),
    /// nor once you're already in it.
    public static func ahead(of p: GeoPoint, heading: Double, in spots: [PoliceSpot]) -> (spot: PoliceSpot, distance: Double)? {
        guard (p.speed ?? 0) >= CameraAhead.minSpeed else { return nil }
        return spots.compactMap { s -> (PoliceSpot, Double)? in
            let d = p.distance(to: s.center)
            guard d > radius / 2, d <= CameraAhead.warnDistance(atSpeed: p.speed) + radius / 2,
                  CameraAhead.angle(CameraAhead.bearing(p, s.center), heading) <= aheadCone,
                  CameraAhead.sideways(of: s.center, from: p, heading: heading) <= maxSideways else { return nil }
            return (s, d)
        }
        .min { $0.1 < $1.1 }
    }

    // MARK: home area focus

    /// Home area focus waits until the local police gear is known: this many confirmed police hits inside the home
    /// area, on at least `homeFocusDrives` drives (so one car crossed several times on one drive isn't enough).
    public static let homeFocusHits = 5
    public static let homeFocusDrives = 2

    /// Confirmed police hits inside the circle, and on how many drives.
    public static func confirmedHits(_ sightings: [PoliceSighting], near center: GeoPoint, within meters: Double) -> (hits: Int, drives: Int) {
        let inside = sightings.filter { $0.isConfirmed && $0.point.distance(to: center) <= meters }
        return (inside.count, Set(inside.map(\.driveID)).count)
    }

    public static func homeFocusReady(_ sightings: [PoliceSighting], near center: GeoPoint, within meters: Double) -> Bool {
        let c = confirmedHits(sightings, near: center, within: meters)
        return c.hits >= homeFocusHits && c.drives >= homeFocusDrives
    }

    /// "Police spot ahead. Police were here on 3 drives."
    public static func speech(for s: PoliceSpot) -> String {
        "Police spot ahead. Police were here on \(s.drives) drives."
    }
}
