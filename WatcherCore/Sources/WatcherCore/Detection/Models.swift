import Foundation

/// A GPS fix attached to a sighting.
public struct GeoPoint: Sendable, Codable, Equatable {
    public var latitude: Double
    public var longitude: Double
    /// Metres per second; negative or nil when unknown.
    public var speed: Double?
    public var accuracy: Double?
    /// Compass direction of travel (0 = north), when GPS knows it.
    public var course: Double?

    public init(latitude: Double, longitude: Double, speed: Double? = nil, accuracy: Double? = nil, course: Double? = nil) {
        self.latitude = latitude; self.longitude = longitude; self.speed = speed; self.accuracy = accuracy; self.course = course
    }

    /// Haversine distance in metres.
    public func distance(to o: GeoPoint) -> Double {
        let r = 6_371_000.0
        let dLat = (o.latitude - latitude) * .pi / 180, dLon = (o.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(latitude * .pi / 180) * cos(o.latitude * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// How loud an incident is. Ordered.
public enum AlertLevel: Int, Sendable, Codable, Comparable, CaseIterable {
    case none = 0     // logged only
    case info = 1     // soft chime (cameras, weak evidence)
    case caution = 2  // two-note tone + short speech
    case alert = 3    // rising tone + speech

    public static func < (a: AlertLevel, b: AlertLevel) -> Bool { a.rawValue < b.rawValue }

    public var title: String {
        switch self {
        case .none: return "Logged"
        case .info: return "Info"
        case .caution: return "Caution"
        case .alert: return "Alert"
        }
    }
}

/// Everything heard from one emitter (BLE address or BSSID) that matched a signature, until it goes quiet.
public struct Encounter: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var emitterKey: String
    public var medium: Sighting.Medium
    public var address: String
    public var label: String
    public var vendor: String?
    public var firstSeen: Date
    public var lastSeen: Date
    public var sightings: Int
    public var peakRSSI: Int
    public var lastRSSI: Int
    public var peakLocation: GeoPoint?
    public var firstLocation: GeoPoint?
    public var lastLocation: GeoPoint?
    public var signatureIDs: [String]
    public var bestTier: Int
    public var category: SignatureCategory
    /// At least one matched signature may alert on its own.
    public var canAlertAlone: Bool
    public var incidentID: UUID?
    /// Short evidence lines for the review screen ("Company 0x034D with an X87 serial…").
    public var evidence: [String]
    /// Signal strength over time, strongest per second (thinned on long encounters), for the review graph.
    public var rssiTrace: [RSSIPoint]? = nil
    /// Seconds per trace point: 1, doubling each time the trace is thinned.
    public var traceStep: Int? = nil

    public var duration: TimeInterval { lastSeen.timeIntervalSince(firstSeen) }

    /// Add a reading to the trace: the strongest reading per time step (1 s to start), at most 1,200 points. When
    /// it fills up, the step doubles and neighbouring points merge, keeping the stronger: evenly spaced, peaks kept.
    mutating func addTrace(_ t: Date, _ rssi: Int) {
        let step = traceStep ?? 1
        let bucket = max(0, Int(t.timeIntervalSince(firstSeen))) / step * step
        var tr = rssiTrace ?? []
        if let last = tr.last, last.s == bucket {
            if rssi > last.r { tr[tr.count - 1].r = rssi }
        } else {
            tr.append(RSSIPoint(s: bucket, r: rssi))
        }
        if tr.count > 1200 {
            let wider = step * 2
            var merged: [RSSIPoint] = []
            for p in tr {
                let b = p.s / wider * wider
                if let last = merged.last, last.s == b {
                    if p.r > last.r { merged[merged.count - 1].r = p.r }
                } else {
                    merged.append(RSSIPoint(s: b, r: p.r))
                }
            }
            tr = merged
            traceStep = wider
        }
        rssiTrace = tr
    }

    /// What the signal did, in a few words: passed, coming closer, moving away, or stayed near.
    public var trend: String? {
        guard let tr = rssiTrace, tr.count >= 4, let first = tr.first, let last = tr.last else { return nil }
        let span = last.s - first.s
        guard span >= 4 else { return nil }
        let values = tr.map(\.r)
        let lo = values.min()!, hi = values.max()!
        let peak = tr.first { $0.r == hi }!
        let frac = Double(peak.s - first.s) / Double(span)
        if span >= 120 && hi - lo <= 12 { return "Steady for \(span / 60) min: stayed near you" }
        if frac < 0.2 { return "Strongest at first, then faded: moving away" }
        if frac > 0.8 { return "Strongest at the end: coming closer" }
        return "Rose, then faded: passed you"
    }
}

/// One point of an encounter's signal graph: seconds since it was first heard, and dBm.
public struct RSSIPoint: Sendable, Codable, Equatable {
    public var s: Int
    public var r: Int
    public init(s: Int, r: Int) { self.s = s; self.r = r }
}

/// The same police device stayed near a moving car: possibly following or pacing.
public struct Pacing: Sendable, Codable, Equatable {
    public var minutes: Double
    public var meters: Double
    public var emitterKey: String
    public init(minutes: Double, meters: Double, emitterKey: String) {
        self.minutes = minutes; self.meters = meters; self.emitterKey = emitterKey
    }
}

/// A scene: encounters that started close together in time (several devices of one patrol car, a traffic stop).
public struct Incident: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var encounterIDs: [UUID]
    public var level: AlertLevel
    public var probability: Double
    public var headline: String
    /// Highest level actually played aloud, if any.
    public var alertedLevel: AlertLevel?
    public var label: Verdict?
    public var location: GeoPoint?
    public var categories: [SignatureCategory]
    /// The encounter that set the score: labels credit only its signatures.
    public var scoringEncounterID: UUID?
    /// Why it stayed quiet, if it did ("known spot").
    public var suppressedReason: String?
    /// What the owner saw when it wasn't police (fire truck, ambulance…). Saved for tuning the rules.
    public var seen: SeenVehicle? = nil
    /// Set when a police device in this hit stayed with the car for minutes and miles.
    public var pacing: Pacing? = nil
    /// The distance word last said aloud: 0 distant, 1 nearby, 2 close. A stronger one later is said once more.
    public var spokenBand: Int? = nil
}

/// What a hit really was, when the owner saw it wasn't police. Kept with the label so the rules can be tuned
/// later (fire and EMS often carry the same routers as police). Picking one also counts as "Not police".
public enum SeenVehicle: String, Sendable, Codable, CaseIterable, Identifiable {
    case fireTruck, ambulance, towTruck, utilityTruck, bus, securityPatrol, otherVehicle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fireTruck: return "Fire truck"
        case .ambulance: return "Ambulance"
        case .towTruck: return "Tow truck"
        case .utilityTruck: return "City / utility truck"
        case .bus: return "Bus"
        case .securityPatrol: return "Security patrol"
        case .otherVehicle: return "Other vehicle"
        }
    }

    public var symbol: String {
        switch self {
        case .fireTruck: return "flame.fill"
        case .ambulance: return "cross.case.fill"
        case .towTruck: return "car.rear.waves.up"
        case .utilityTruck: return "wrench.and.screwdriver.fill"
        case .bus: return "bus.fill"
        case .securityPatrol: return "shield.lefthalf.filled"
        case .otherVehicle: return "car.fill"
        }
    }
}

/// The owner's verdict on an incident, given after the drive.
public enum Verdict: String, Sendable, Codable, CaseIterable {
    case unsure         // "Not sure" — the default; changes nothing
    case confirmed      // "Confirmed police" — I saw police
    case parked         // "Police, parked / known spot" — real, but expected here (station, usual spot)
    case falseAlarm     // "Not police" — I saw what it actually was
    case mine           // "It's mine"

    public var title: String {
        switch self {
        case .unsure: return "Not sure"
        case .confirmed: return "Confirmed police"
        case .parked: return "Police, parked / known spot"
        case .falseAlarm: return "Not police (I saw what it was)"
        case .mine: return "It's mine"
        }
    }

    public var short: String {
        switch self {
        case .unsure: return "Not sure"
        case .confirmed: return "Police"
        case .parked: return "Known spot"
        case .falseAlarm: return "Not police"
        case .mine: return "Mine"
        }
    }
}

/// "Mark police": the owner (by Siri, Shortcuts or a button) says police are here right now.
public struct Mark: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var time: Date
    public var location: GeoPoint?
    /// "Not sure it was police": counts half for self-tuning and never confirms a hit by itself. Optional: older
    /// files don't have it, and a sure mark leaves it out.
    public var unsure: Bool?
    public var isUnsure: Bool { unsure == true }
    public init(id: UUID = UUID(), time: Date, location: GeoPoint?, unsure: Bool = false) {
        self.id = id; self.time = time; self.location = location; self.unsure = unsure ? true : nil
    }
}

public struct DetectionConfig: Sendable, Codable, Equatable {
    /// An encounter closes after this long without a sighting.
    public var encounterGap: TimeInterval = 90
    /// An encounter starting within this long of an open incident's last activity joins it.
    public var incidentJoin: TimeInterval = 60
    /// After an audible alert, the same device doesn't alert again for this long.
    public var deviceCooldown: TimeInterval = 600
    /// Minimum gap between any two audible alerts.
    public var globalGap: TimeInterval = 20
    /// A "now nearby / now close" follow-up may come sooner: a passing car is only strong for seconds.
    public var closerGap: TimeInterval = 10
    /// Below this speed (m/s), info and caution alerts stay silent. 2.2 m/s ≈ 5 mph.
    public var quietBelowSpeed: Double = 2.2
    /// Ignore BLE sightings weaker than this (dBm).
    public var rssiFloor: Int = -95
    /// An incident never spans more than this from its start; later encounters open a new one.
    public var incidentMaxLength: TimeInterval = 180
    /// Probability thresholds for levels.
    public var alertAt: Double = 0.70
    public var cautionAt: Double = 0.5
    public var infoAt: Double = 0.3
    /// Log-odds bonuses.
    public var comboBonus: Double = 1.5
    public var contextBonus: Double = 0.75
    public var watchlistBonus: Double = 2.0
    /// Pacing: the same police device heard for this long (gaps under `pacingMaxGap`) while the car moved this far.
    public var pacingMinDuration: TimeInterval = 240
    public var pacingMinDistance: Double = 1500
    public var pacingMaxGap: TimeInterval = 180

    public init() {}
}
