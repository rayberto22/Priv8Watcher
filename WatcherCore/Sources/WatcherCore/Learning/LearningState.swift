import Foundation

/// A place where police gear is expected (a station lot, a parked cruiser on a commute): sound off there for those
/// categories, still logged.
public struct Lockout: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    /// Geohash-7 cells (the spot and its neighbours).
    public var cells: [String]
    public var categories: [SignatureCategory]
    /// The devices it quiets (public addresses; siblings count too). Empty with `anyDevice` = every device of
    /// these categories with a random address (they can't be recognised again by address).
    public var emitterKeys: [String] = []
    public var anyRandomDevice: Bool = false
    public var created: Date
    /// The incident whose label made it, so re-labelling can take it back.
    public var incidentID: UUID?
    public var note: String
    public var latitude: Double
    public var longitude: Double
}

/// What Watcher has learned from the owner's labels. Saved as `learning.json`.
public struct LearningState: Sendable, Codable, Equatable {
    public struct Counts: Sendable, Codable, Equatable {
        public var confirmed: Double = 0
        public var falseAlarm: Double = 0
        public init() {}
        public var total: Double { confirmed + falseAlarm }
    }

    /// One emitter in a labelled incident, with what the learning needs to know about it.
    public struct Emitter: Sendable, Codable, Equatable {
        public var key: String
        public var policeClass: Bool
        public var publicAddress: Bool
        public init(key: String, policeClass: Bool, publicAddress: Bool) {
            self.key = key; self.policeClass = policeClass; self.publicAddress = publicAddress
        }
    }

    public var signatureCounts: [String: Counts] = [:]
    public var deviceFalseCounts: [String: Int] = [:]
    /// Emitter keys that never alert ("It's mine", or a non-police device marked false twice).
    public var muted: Set<String> = []
    /// Police-class public addresses confirmed once → always alert, until the date (30 days).
    public var watchlist: [String: Date] = [:]
    /// Fixed cameras already announced → quiet until the date (7 days).
    public var knownCameras: [String: Date] = [:]
    public var lockouts: [Lockout] = []
    public var history: [LabelRecord] = []
    /// Geohash-7 cells of suggested known spots the owner said no to (optional: older files don't have it).
    public var dismissedSpots: Set<String>? = nil
    /// Rules learned from the owner's police marks (see SelfTuning). Optional: older files don't have them.
    public var learnedRules: [LearnedRule]? = nil
    /// What self-tuning remembers between drives.
    public var tuning: SelfTuningMemory? = nil
    /// Where and when police were heard or marked, for police hot-spot warnings (180 days).
    public var policeSightings: [PoliceSighting]? = nil
    /// Police spots you said not to warn about.
    public var mutedPoliceSpots: [GeoPoint]? = nil

    public struct LabelRecord: Sendable, Codable, Equatable {
        public var incidentID: UUID
        public var label: Verdict
        public var at: Date
        public var signatureIDs: [String]
        public var emitters: [Emitter]
        /// What it really was, when the owner said (fire truck, ambulance…). For tuning; the learning ignores it.
        public var seen: SeenVehicle? = nil
    }

    public static let watchlistDays = 30.0
    public static let knownCameraDays = 7.0

    public init() {}

    /// Beta priors with 20 pseudo-counts, so a single label can't swing a signature across a threshold.
    public static func prior(tier: Int) -> (alpha: Double, beta: Double) {
        switch tier {
        case 4...: return (16, 4)
        case 3: return (12, 8)
        case 2: return (8, 12)
        default: return (4, 16)
        }
    }

    static func priorMean(tier: Int) -> Double {
        if tier >= 5 { return 0.95 }
        if tier <= 0 { return 0.05 }
        let p = prior(tier: tier)
        return p.alpha / (p.alpha + p.beta)
    }

    /// Learned probability that an incident with this signature is real police. The 20-count prior keeps one label
    /// from swinging it; however many labels, it stays between the means of the tiers either side of its own.
    public func probability(of s: Signature) -> Double {
        let p = Self.prior(tier: s.tier)
        let c = signatureCounts[s.id] ?? Counts()
        let raw = (p.alpha + c.confirmed) / (p.alpha + p.beta + c.total)
        return min(Self.priorMean(tier: s.tier + 1), max(Self.priorMean(tier: s.tier - 1), raw))
    }

    /// Confirmed this often with no "Not police": its hits drop the word "Possible".
    public static let provenConfirmations = 5.0

    /// A rule the owner has confirmed at least 5 times and never marked "Not police".
    public func isProven(_ id: String) -> Bool {
        let c = signatureCounts[id] ?? Counts()
        return c.confirmed >= Self.provenConfirmations && c.falseAlarm == 0
    }

    public func isWatched(_ key: String, at now: Date) -> Bool { (watchlist[key].map { $0 > now }) ?? false }
    public func isKnownCamera(_ key: String, at now: Date) -> Bool { (knownCameras[key].map { $0 > now }) ?? false }

    public mutating func rememberCamera(_ key: String, at now: Date) {
        knownCameras[key] = now.addingTimeInterval(Self.knownCameraDays * 86_400)
    }

    /// The lockout covering this place and one of these devices, if any. A lockout quiets the devices it was made
    /// for (or their sibling addresses); for random-address devices, any of its categories.
    public func lockout(at p: GeoPoint?, emitters: [Emitter], categories: [SignatureCategory]) -> Lockout? {
        guard let p, !lockouts.isEmpty else { return nil }
        let cell = Geohash.encode(latitude: p.latitude, longitude: p.longitude)
        return lockouts.first { l in
            guard l.cells.contains(cell) else { return false }
            for e in emitters {
                if l.emitterKeys.contains(where: { Self.sameDevice($0, e.key) }) { return true }
                if l.anyRandomDevice, !e.publicAddress, !Set(l.categories).isDisjoint(with: categories) { return true }
            }
            return false
        }
    }

    static func sameDevice(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let x = a.split(separator: ":", maxSplits: 1).last.flatMap({ MACAddress(String($0)) }),
              let y = b.split(separator: ":", maxSplits: 1).last.flatMap({ MACAddress(String($0)) }) else { return false }
        return x.isSibling(of: y)
    }

    /// Apply a label. `previous` is the incident's old label, undone first so re-labelling doesn't double count.
    /// `signatureIDs`: only the signatures of the encounter that set the incident's score.
    public mutating func apply(_ label: Verdict, previous: Verdict?, incidentID: UUID, signatureIDs: [String],
                               emitters: [Emitter], location: GeoPoint?, categories: [SignatureCategory], at date: Date,
                               seen: SeenVehicle? = nil) {
        if let previous, let old = history.last(where: { $0.incidentID == incidentID }) {
            revert(previous, record: old)
            history.removeAll { $0.incidentID == incidentID }
        }
        let sigs = Array(Set(signatureIDs))
        switch label {
        case .confirmed:
            for s in sigs { signatureCounts[s, default: Counts()].confirmed += 1 }
            for e in emitters where e.policeClass && e.publicAddress {
                watchlist[e.key] = date.addingTimeInterval(Self.watchlistDays * 86_400)
                muted.remove(e.key)
            }
        case .falseAlarm:
            for s in sigs { signatureCounts[s, default: Counts()].falseAlarm += 1 }
            for e in emitters {
                deviceFalseCounts[e.key, default: 0] += 1
                guard deviceFalseCounts[e.key, default: 0] >= 2, !isWatched(e.key, at: date) else { continue }
                if e.policeClass {
                    // Never mute police gear everywhere: quiet it where it keeps showing up instead.
                    addLockout(at: location, categories: categories.filter(\.isPoliceClass), emitters: [e], incidentID: incidentID,
                               note: "Marked not police twice", at: date)
                } else {
                    muted.insert(e.key)
                }
            }
        case .parked:
            addLockout(at: location, categories: categories.filter(\.isPoliceClass), emitters: emitters.filter(\.policeClass),
                       incidentID: incidentID, note: "Police, parked / known spot", at: date)
        case .mine:
            for e in emitters { muted.insert(e.key); watchlist[e.key] = nil }
        case .unsure:
            break
        }
        history.append(LabelRecord(incidentID: incidentID, label: label, at: date, signatureIDs: sigs, emitters: emitters, seen: seen))
    }

    private mutating func addLockout(at p: GeoPoint?, categories: [SignatureCategory], emitters: [Emitter], incidentID: UUID,
                                     note: String, at date: Date) {
        guard let p, !categories.isEmpty || !emitters.isEmpty else { return }
        lockouts.append(Lockout(id: UUID(), cells: Geohash.neighbourhood(latitude: p.latitude, longitude: p.longitude),
                                categories: categories, emitterKeys: emitters.filter(\.publicAddress).map(\.key),
                                anyRandomDevice: emitters.contains { !$0.publicAddress } || emitters.isEmpty,
                                created: date, incidentID: incidentID, note: note,
                                latitude: p.latitude, longitude: p.longitude))
    }

    private mutating func revert(_ label: Verdict, record r: LabelRecord) {
        lockouts.removeAll { $0.incidentID == r.incidentID }
        switch label {
        case .confirmed:
            for s in r.signatureIDs { signatureCounts[s, default: Counts()].confirmed = max(0, signatureCounts[s, default: Counts()].confirmed - 1) }
            for e in r.emitters where !history.contains(where: { $0.label == .confirmed && $0.incidentID != r.incidentID && $0.emitters.contains(e) }) {
                watchlist[e.key] = nil
            }
        case .falseAlarm:
            for s in r.signatureIDs { signatureCounts[s, default: Counts()].falseAlarm = max(0, signatureCounts[s, default: Counts()].falseAlarm - 1) }
            for e in r.emitters {
                deviceFalseCounts[e.key] = max(0, (deviceFalseCounts[e.key] ?? 0) - 1)
                if (deviceFalseCounts[e.key] ?? 0) < 2, !history.contains(where: { $0.label == .mine && $0.emitters.contains(e) && $0.incidentID != r.incidentID }) {
                    muted.remove(e.key)
                }
            }
        case .mine:
            for e in r.emitters where (deviceFalseCounts[e.key] ?? 0) < 2 { muted.remove(e.key) }
        case .parked, .unsure:
            break
        }
    }

    /// Accept a suggested known spot: quiet its police devices there (and any random-address police gear).
    public mutating func quietSpot(_ s: SpotSuggestion, at date: Date) {
        lockouts.append(Lockout(id: UUID(), cells: Geohash.neighbourhood(latitude: s.latitude, longitude: s.longitude),
                                categories: s.categories, emitterKeys: s.emitterKeys, anyRandomDevice: true,
                                created: date, incidentID: nil, note: "Alerted here on \(s.driveCount) drives",
                                latitude: s.latitude, longitude: s.longitude))
    }

    /// The owner said no to a suggested spot: don't suggest it again.
    public mutating func dismissSpot(_ s: SpotSuggestion) {
        var d = dismissedSpots ?? []
        d.insert(s.cell)
        dismissedSpots = d
    }

    public mutating func removeLockout(_ id: UUID) { lockouts.removeAll { $0.id == id } }
    public mutating func unmute(_ key: String) { muted.remove(key); deviceFalseCounts[key] = nil }
    public mutating func resetSignature(_ id: String) { signatureCounts[id] = nil }
    public mutating func resetAll() { self = LearningState() }
}
