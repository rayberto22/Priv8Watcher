import Foundation

/// A place where Watcher keeps alerting, drive after drive: probably a station lot or a usual parked cruiser.
public struct SpotSuggestion: Sendable, Equatable, Identifiable {
    /// The first hit's incident ID: unique even when two nearby spots share a geohash cell.
    public var id: String
    /// Geohash-7 cell of the spot's centre.
    public var cell: String
    public var latitude: Double
    public var longitude: Double
    public var driveIDs: [UUID]
    /// When it alerted: the first hit of each drive, oldest first.
    public var dates: [Date]
    public var categories: [SignatureCategory]
    public var emitterKeys: [String]
    public var headline: String
    public var driveCount: Int { Set(driveIDs).count }
}

/// One drive's hits, as the suggester needs them.
public struct DriveHits: Sendable {
    public var driveID: UUID
    public var start: Date
    public var incidents: [Incident]
    public var encounters: [Encounter]
    public var marks: [Mark]
    public init(driveID: UUID, start: Date, incidents: [Incident], encounters: [Encounter], marks: [Mark] = []) {
        self.driveID = driveID; self.start = start; self.incidents = incidents; self.encounters = encounters; self.marks = marks
    }
}

public enum KnownSpots {
    /// Hits within this distance of a spot's centre belong to it.
    public static let radius = 150.0

    /// Places where police-class hits (caution or louder) happened on at least `minDrives` different drives, that
    /// no known spot covers yet and the owner hasn't turned down. Hits labelled not police, mine or parked don't count.
    public static func suggest(_ drives: [DriveHits], learning: LearningState, minDrives: Int = 3) -> [SpotSuggestion] {
        struct Hit { var drive: UUID; var date: Date; var p: GeoPoint; var inc: Incident; var keys: [String] }
        var hits: [Hit] = []
        for d in drives {
            let byID = Dictionary(uniqueKeysWithValues: d.encounters.map { ($0.id, $0) })
            for inc in d.incidents {
                guard inc.level >= .caution, let p = inc.location, inc.suppressedReason == nil,
                      inc.categories.contains(where: \.isPoliceClass) else { continue }
                if let l = inc.label, l == .falseAlarm || l == .mine || l == .parked { continue }
                let keys = inc.encounterIDs.compactMap { byID[$0] }.filter { $0.category.isPoliceClass }.map(\.emitterKey)
                hits.append(Hit(drive: d.driveID, date: inc.start, p: p, inc: inc, keys: keys))
            }
        }
        // Greedy clustering around running centres.
        var clusters: [[Hit]] = []
        for h in hits.sorted(by: { $0.date < $1.date }) {
            if let i = clusters.firstIndex(where: { centre($0.map(\.p)).distance(to: h.p) <= radius }) {
                clusters[i].append(h)
            } else {
                clusters.append([h])
            }
        }
        let dismissed = learning.dismissedSpots ?? []
        var out: [SpotSuggestion] = []
        for c in clusters where Set(c.map(\.drive)).count >= minDrives {
            let mid = centre(c.map(\.p))
            let near = Set(Geohash.neighbourhood(latitude: mid.latitude, longitude: mid.longitude))
            if !near.isDisjoint(with: dismissed) { continue }
            if learning.lockouts.contains(where: { !near.isDisjoint(with: $0.cells) }) { continue }
            let cats = Array(Set(c.flatMap(\.inc.categories).filter(\.isPoliceClass))).sorted { $0.rawValue < $1.rawValue }
            let keys = Array(Set(c.flatMap(\.keys))).sorted().prefix(50)
            let headlines = Dictionary(grouping: c.map(\.inc.headline), by: { $0 })
            out.append(SpotSuggestion(
                id: c[0].inc.id.uuidString,
                cell: Geohash.encode(latitude: mid.latitude, longitude: mid.longitude),
                latitude: mid.latitude, longitude: mid.longitude,
                driveIDs: Array(Set(c.map(\.drive))),
                dates: Dictionary(grouping: c, by: \.drive).values.compactMap { $0.map(\.date).min() }.sorted(),
                categories: cats,
                emitterKeys: Array(keys), headline: headlines.max { $0.value.count < $1.value.count }?.key ?? "Police gear"))
        }
        return out.sorted { $0.driveCount > $1.driveCount }
    }

    static func centre(_ ps: [GeoPoint]) -> GeoPoint {
        GeoPoint(latitude: ps.map(\.latitude).reduce(0, +) / Double(ps.count),
                 longitude: ps.map(\.longitude).reduce(0, +) / Double(ps.count))
    }
}
