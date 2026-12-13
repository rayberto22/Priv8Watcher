import Foundation

/// A decision to make a sound now.
public struct AlertDecision: Sendable, Equatable {
    public var incidentID: UUID
    public var level: AlertLevel
    /// Words to speak, or nil for a tone only.
    public var speech: String?
}

public enum DetectionEvent: Sendable, Equatable {
    case incidentChanged(Incident)
    case alert(AlertDecision)
}

/// The whole detection pipeline for one drive: sightings in, incidents and alert decisions out.
/// Pure and deterministic: time comes only from the sightings, never from the clock.
public struct DetectionEngine: Sendable {
    public var config: DetectionConfig
    public let matcher: SignatureMatcher
    private let vendors: VendorDirectory

    public private(set) var encounters: [UUID: Encounter] = [:]
    public private(set) var incidents: [UUID: Incident] = [:]
    public private(set) var devices = DeviceLog()

    private var openEncounterByEmitter: [String: UUID] = [:]
    private var openIncident: UUID?
    private var lastAudibleAt: Date?
    /// Per emitter: when it last made a sound, and at what level.
    private var lastAlertByEmitter: [String: (at: Date, level: AlertLevel)] = [:]
    private var announcedCameras: Set<String> = []
    /// Signatures an emitter's own broadcasts excluded (e.g. an IDO watch's name in its scan response): they stay
    /// excluded for that emitter all drive.
    private var stickyExclusions: [String: Set<String>] = [:]
    /// Pacing: per police emitter, when and where this stretch of hearing it began, and when it was last heard.
    private var pacingTrack: [String: (since: Date, from: GeoPoint, last: Date)] = [:]
    /// Emitters already announced as pacing (once per drive).
    private var pacedEmitters: Set<String> = []

    public init(config: DetectionConfig = DetectionConfig(), matcher: SignatureMatcher = SignatureMatcher(),
                vendors: VendorDirectory = .shared) {
        self.config = config
        self.matcher = matcher
        self.vendors = vendors
    }

    /// Restore a drive's state after a relaunch (encounters and incidents from disk).
    public mutating func restore(encounters: [Encounter], incidents: [Incident], devices: DeviceLog) {
        self.encounters = Dictionary(uniqueKeysWithValues: encounters.map { ($0.id, $0) })
        self.incidents = Dictionary(uniqueKeysWithValues: incidents.map { ($0.id, $0) })
        self.devices = devices
        for i in incidents where i.alertedLevel != nil {
            for e in i.encounterIDs.compactMap({ self.encounters[$0] }) {
                lastAlertByEmitter[e.emitterKey] = (i.end, i.alertedLevel!)
            }
            if i.pacing != nil {
                for e in i.encounterIDs.compactMap({ self.encounters[$0] }) where e.category.isPoliceClass {
                    pacedEmitters.insert(e.emitterKey)
                }
            }
        }
    }

    // MARK: ingest

    public mutating func ingest(_ s: Sighting, location: GeoPoint?, learning: LearningState) -> [DetectionEvent] {
        let mac = MACAddress(s.address)
        let vendor = mac.flatMap { vendors.vendor(for: $0, bleAddressType: s.medium == .ble ? s.addressType : nil) }
        let key = s.emitterKey
        var signatures: [Signature] = []
        if s.rssi >= config.rssiFloor, !MACAddress.isOwnBondedDevice(bleAddressType: s.medium == .ble ? s.addressType : nil) {
            let r = matcher.evaluate(s)
            let excluded = r.excluded.union(matcher.exclusions(s))
            if !excluded.isEmpty { stickyExclusions[key, default: []].formUnion(excluded) }
            let sticky = stickyExclusions[key] ?? []
            signatures = r.matched.filter { !sticky.contains($0.id) }
            if !excluded.isEmpty, let id = openEncounterByEmitter[key] { dropExcluded(id, sticky) }
        }
        devices.record(s, location: location, signatureIDs: signatures.map(\.id), vendor: vendor)
        guard let best = signatures.first else { return [] }
        if learning.muted.contains(key) { return [] }

        // Encounter
        var enc: Encounter
        if let id = openEncounterByEmitter[key], var e = encounters[id], s.time.timeIntervalSince(e.lastSeen) <= config.encounterGap {
            e.lastSeen = max(e.lastSeen, s.time)
            e.sightings += 1
            e.lastRSSI = s.rssi
            e.lastLocation = location ?? e.lastLocation
            if s.rssi > e.peakRSSI { e.peakRSSI = s.rssi; e.peakLocation = location ?? e.peakLocation }
            for sig in signatures where !e.signatureIDs.contains(sig.id) {
                e.signatureIDs.append(sig.id)
                e.evidence.append(sig.why)
            }
            if best.tier > e.bestTier { e.bestTier = best.tier; e.category = best.category }
            e.canAlertAlone = e.canAlertAlone || signatures.contains(where: \.alertAlone)
            if s.medium == .ble, let n = s.advertisement?.name, !n.isEmpty { e.label = n }
            e.addTrace(s.time, s.rssi)
            enc = e
        } else {
            enc = Encounter(
                id: UUID(), emitterKey: key, medium: s.medium, address: s.address, label: s.label, vendor: vendor,
                firstSeen: s.time, lastSeen: s.time, sightings: 1, peakRSSI: s.rssi, lastRSSI: s.rssi,
                peakLocation: location, firstLocation: location, lastLocation: location,
                signatureIDs: signatures.map(\.id), bestTier: best.tier, category: best.category,
                canAlertAlone: signatures.contains(where: \.alertAlone), incidentID: nil, evidence: signatures.map(\.why))
            enc.addTrace(s.time, s.rssi)
            openEncounterByEmitter[key] = enc.id
        }

        // Incident: a scene. Only police-class gear keeps it open, and it never runs past its maximum length, so a
        // downtown full of buses and building radios can't hide a cruiser that arrives later.
        if enc.incidentID == nil {
            if enc.category.isFixed {
                enc.incidentID = newIncident(at: s.time, location: location)
            } else if let open = openIncident, let inc = incidents[open],
                      s.time.timeIntervalSince(inc.end) <= config.incidentJoin,
                      s.time.timeIntervalSince(inc.start) <= config.incidentMaxLength {
                enc.incidentID = open
            } else {
                let id = newIncident(at: s.time, location: location)
                openIncident = id
                enc.incidentID = id
            }
            incidents[enc.incidentID!]!.encounterIDs.append(enc.id)
        }
        encounters[enc.id] = enc
        let incidentID = enc.incidentID!
        if enc.category.isPoliceClass || enc.category.isFixed || incidents[incidentID]!.encounterIDs.count == 1 {
            incidents[incidentID]!.end = max(incidents[incidentID]!.end, s.time)
        }
        if incidents[incidentID]!.location == nil || enc.category.isPoliceClass && enc.peakRSSI == s.rssi {
            incidents[incidentID]!.location = location ?? incidents[incidentID]!.location
        }

        let before = incidents[incidentID]!
        rescore(incidentID, learning: learning)
        var events: [DetectionEvent] = []
        if incidents[incidentID]! != before || enc.sightings == 1 { events.append(.incidentChanged(incidents[incidentID]!)) }
        trackPacing(enc, location: location, at: s.time)
        if let decision = decideAlert(incidentID, trigger: enc, location: location, now: s.time, learning: learning)
            ?? decideCloser(incidentID, trigger: enc, rssi: s.rssi, now: s.time, learning: learning)
            ?? decidePacing(incidentID, trigger: enc, location: location, now: s.time, learning: learning) {
            events.append(.alert(decision))
            events.append(.incidentChanged(incidents[incidentID]!))
        }
        return events
    }

    /// Close encounters that have gone quiet. Call every few seconds with the time of the latest sighting.
    public mutating func expire(now: Date) {
        for (key, id) in openEncounterByEmitter {
            if let e = encounters[id], now.timeIntervalSince(e.lastSeen) > config.encounterGap {
                openEncounterByEmitter[key] = nil
            }
        }
        if let open = openIncident, let inc = incidents[open],
           now.timeIntervalSince(inc.end) > config.incidentJoin || now.timeIntervalSince(inc.start) > config.incidentMaxLength {
            openIncident = nil
        }
    }

    /// Re-score every incident (after a label changes what was learned).
    public mutating func rescoreAll(learning: LearningState) {
        for id in incidents.keys { rescore(id, learning: learning) }
    }

    /// Put back the device log after a privacy trim.
    public mutating func replaceDevices(_ d: DeviceLog) { devices = d }

    public mutating func setLabel(_ label: Verdict?, seen: SeenVehicle? = nil, for incidentID: UUID) {
        incidents[incidentID]?.label = label
        incidents[incidentID]?.seen = seen
    }

    public func encounters(in incident: Incident) -> [Encounter] {
        incident.encounterIDs.compactMap { encounters[$0] }
    }

    /// Remove signatures that became excluded from an open encounter, and recompute what it is.
    private mutating func dropExcluded(_ id: UUID, _ excluded: Set<String>) {
        guard var e = encounters[id] else { return }
        let keep = e.signatureIDs.filter { !excluded.contains($0) }
        guard keep.count != e.signatureIDs.count else { return }
        e.signatureIDs = keep
        let sigs = keep.compactMap { matcher.catalog.signature($0) }.sorted { $0.tier > $1.tier }
        e.bestTier = sigs.first?.tier ?? 0
        e.category = sigs.first?.category ?? e.category
        e.canAlertAlone = sigs.contains(where: \.alertAlone)
        e.evidence = sigs.map(\.why)
        encounters[id] = e
    }

    /// The emitters of an incident as the learning needs them.
    public func learningEmitters(_ inc: Incident) -> [LearningState.Emitter] {
        encounters(in: inc).map { e in
            let mac = MACAddress(e.address)
            let pub = mac.map { !$0.isLocallyAdministered && !$0.isMulticast } ?? false
            let randomBLE = e.medium == .ble && (devices.devices[e.emitterKey]?.addressType ?? 0) == 1
            return LearningState.Emitter(key: e.emitterKey, policeClass: e.category.isPoliceClass, publicAddress: pub && !randomBLE)
        }
    }

    /// Signatures of the encounter that set the incident's score (what a label should credit).
    public func scoringSignatures(_ inc: Incident) -> [String] {
        guard let id = inc.scoringEncounterID, let e = encounters[id] else {
            return Array(Set(encounters(in: inc).flatMap(\.signatureIDs)))
        }
        return e.signatureIDs
    }

    // MARK: scoring

    private mutating func newIncident(at t: Date, location: GeoPoint?) -> UUID {
        let id = UUID()
        incidents[id] = Incident(id: id, start: t, end: t, encounterIDs: [], level: .none, probability: 0,
                                 headline: "", alertedLevel: nil, label: nil, location: location, categories: [],
                                 scoringEncounterID: nil, suppressedReason: nil)
        return id
    }

    private static func logit(_ p: Double) -> Double { log(p / (1 - p)) }
    private static func sigmoid(_ x: Double) -> Double { 1 / (1 + exp(-x)) }

    private mutating func rescore(_ id: UUID, learning: LearningState) {
        guard var inc = incidents[id] else { return }
        let encs = encounters(in: inc).filter { !learning.muted.contains($0.emitterKey) }
        var bestP = 0.0
        var bestSignature: String?
        var alertable: [Encounter] = []
        inc.scoringEncounterID = nil
        for e in encs {
            let watch = learning.isWatched(e.emitterKey, at: e.lastSeen)
            // Watchlisted devices get a boost, but context-only rules still never alert on their own.
            let sigs = e.signatureIDs.compactMap { matcher.catalog.signature($0) }.filter(\.alertAlone)
            guard !sigs.isEmpty else { continue }
            let best = sigs.max { learning.probability(of: $0) < learning.probability(of: $1) }
            var p = best.map { learning.probability(of: $0) } ?? 0
            if watch { p = Self.sigmoid(Self.logit(max(0.01, min(0.99, p))) + config.watchlistBonus) }
            alertable.append(e)
            if p > bestP { bestP = p; inc.scoringEncounterID = e.id; bestSignature = best?.id }
        }
        let categories = Array(Set(encs.map(\.category))).sorted { $0.rawValue < $1.rawValue }
        inc.categories = categories
        let cameraOnly = !encs.isEmpty && encs.allSatisfy { $0.category.isFixed }
        if alertable.isEmpty {
            inc.probability = 0
            inc.level = .none
        } else {
            var x = Self.logit(max(0.01, min(0.99, bestP)))
            // Combo: two physically different police-class devices of different kinds (a box's BLE and WiFi
            // radios, or a router's extra networks, count once).
            let police = Self.deviceGroups(alertable.filter { $0.category.isPoliceClass })
            let kinds = Set(police.map { Set($0.map(\.category)) }.flatMap { $0 })
            if police.count >= 2 && kinds.count >= 2 { x += config.comboBonus }
            let context = encs.filter { $0.category == .router || $0.category == .radio }
            if !police.isEmpty, context.contains(where: { c in !police.flatMap { $0 }.contains { Self.sameBox($0, c) } }) {
                x += config.contextBonus
            }
            let p = Self.sigmoid(x)
            inc.probability = p
            if cameraOnly {
                inc.level = p >= config.infoAt ? .info : .none
            } else {
                inc.level = p >= config.alertAt ? .alert : p >= config.cautionAt ? .caution : p >= config.infoAt ? .info : .none
            }
        }
        inc.headline = Self.headline(for: encs, alertable: alertable,
                                     proven: bestSignature.map(learning.isProven) ?? false)
        incidents[id] = inc
    }

    static func sameBox(_ a: Encounter, _ b: Encounter) -> Bool {
        guard let x = MACAddress(a.address), let y = MACAddress(b.address) else { return false }
        return x.isSibling(of: y)
    }

    /// Encounters grouped into physical devices.
    static func deviceGroups(_ encs: [Encounter]) -> [[Encounter]] {
        var groups: [[Encounter]] = []
        for e in encs {
            if let i = groups.firstIndex(where: { $0.contains { sameBox($0, e) } }) { groups[i].append(e) } else { groups.append([e]) }
        }
        return groups
    }

    /// `proven`: the rule behind the hit was confirmed 5+ times and never wrong, so "Possible" is dropped.
    static func headline(for encs: [Encounter], alertable: [Encounter], proven: Bool) -> String {
        let h = headline(for: encs, alertable: alertable)
        guard proven, !alertable.isEmpty, h.hasPrefix("Possible ") else { return h }
        let rest = h.dropFirst("Possible ".count)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    static func headline(for encs: [Encounter], alertable: [Encounter]) -> String {
        let pool = alertable.isEmpty ? encs : alertable
        let cats = Set(pool.map(\.category))
        let police = deviceGroups(pool.filter { $0.category.isPoliceClass }).count
        if cats.contains(.vehicle) { return "Possible police vehicle" }
        if police >= 2 { return "Possible police vehicle (\(police) devices)" }
        if cats.contains(.bodyCam) { return "Possible body camera" }
        if cats.contains(.policeVideo) { return "Possible police video equipment" }
        if cats.contains(.axon) { return "Axon device nearby" }
        if cats.contains(.camera) { return "Surveillance camera" }
        if cats.contains(.router) { return "Fleet router" }
        return "Radio equipment"
    }

    public static func distanceWord(_ rssi: Int) -> String {
        ["distant", "nearby", "close"][distanceBand(rssi)]
    }

    /// 0 distant, 1 nearby, 2 close.
    public static func distanceBand(_ rssi: Int) -> Int {
        rssi >= -60 ? 2 : rssi >= -75 ? 1 : 0
    }

    // MARK: getting closer

    /// After a police warning, say once more when the same police device is heard in a stronger distance band
    /// ("now nearby", then "now close"), so the driver knows it's coming closer. Each band is said once per hit.
    private mutating func decideCloser(_ id: UUID, trigger: Encounter, rssi: Int, now: Date,
                                       learning: LearningState) -> AlertDecision? {
        guard var inc = incidents[id], let said = inc.alertedLevel, said >= .caution,
              trigger.category.isPoliceClass, trigger.canAlertAlone,
              !learning.muted.contains(trigger.emitterKey) else { return nil }
        let band = Self.distanceBand(rssi)
        guard band > (inc.spokenBand ?? 2) else { return nil }
        // Shorter gap than other alerts: drop, never queue. The next sighting tries again.
        if let last = lastAudibleAt, now.timeIntervalSince(last) < config.closerGap { return nil }
        inc.spokenBand = band
        incidents[id] = inc
        lastAudibleAt = now
        for e in encounters(in: inc) { lastAlertByEmitter[e.emitterKey] = (now, said) }
        return AlertDecision(incidentID: id, level: said, speech: "\(inc.headline), now \(Self.distanceWord(rssi)).")
    }

    // MARK: pacing

    /// Remember how long, and over what distance, each police device that can alert on its own has been heard.
    private mutating func trackPacing(_ enc: Encounter, location: GeoPoint?, at t: Date) {
        guard enc.category.isPoliceClass, enc.canAlertAlone, let location else { return }
        if var p = pacingTrack[enc.emitterKey], t.timeIntervalSince(p.last) <= config.pacingMaxGap {
            p.last = max(p.last, t)
            pacingTrack[enc.emitterKey] = p
        } else {
            pacingTrack[enc.emitterKey] = (t, location, t)
        }
    }

    /// One alert per device per drive when it has stayed with a moving car: heard for minutes while the car
    /// covered real distance. A cruiser parked by the road, or one next to you at a long light, doesn't count.
    private mutating func decidePacing(_ id: UUID, trigger: Encounter, location: GeoPoint?, now: Date,
                                       learning: LearningState) -> AlertDecision? {
        let key = trigger.emitterKey
        guard !pacedEmitters.contains(key), let p = pacingTrack[key], let location,
              var inc = incidents[id], inc.level >= .caution, inc.pacing == nil else { return nil }
        let duration = now.timeIntervalSince(p.since), meters = p.from.distance(to: location)
        guard duration >= config.pacingMinDuration, meters >= config.pacingMinDistance else { return nil }
        if let last = lastAudibleAt, now.timeIntervalSince(last) < config.globalGap { return nil }
        if learning.lockout(at: location, emitters: learningEmitters(inc), categories: inc.categories) != nil { return nil }
        // One announcement per car: every police device of this hit counts as announced.
        pacedEmitters.insert(key)
        for e in encounters(in: inc) where e.category.isPoliceClass { pacedEmitters.insert(e.emitterKey) }
        inc.pacing = Pacing(minutes: duration / 60, meters: meters, emitterKey: key)
        inc.alertedLevel = max(inc.alertedLevel ?? .none, inc.level)
        incidents[id] = inc
        lastAudibleAt = now
        for e in encounters(in: inc) { lastAlertByEmitter[e.emitterKey] = (now, .alert) }
        let minutes = Int(duration / 60)
        return AlertDecision(incidentID: id, level: .alert, speech: "\(inc.headline), near you for \(minutes) minutes.")
    }

    // MARK: alert policy

    private mutating func decideAlert(_ id: UUID, trigger: Encounter, location: GeoPoint?, now: Date,
                                      learning: LearningState) -> AlertDecision? {
        guard var inc = incidents[id], inc.level >= .info else { return nil }
        // Only louder than what this incident already said.
        if let said = inc.alertedLevel, inc.level <= said { return nil }
        // Global gap: drop, never queue. A device still present will try again on its next sighting.
        if let last = lastAudibleAt, now.timeIntervalSince(last) < config.globalGap { return nil }
        // Per-device cooldown, unless this device is now part of something louder.
        if let prev = lastAlertByEmitter[trigger.emitterKey], now.timeIntervalSince(prev.at) < config.deviceCooldown,
           inc.level <= prev.level { return nil }
        // Parked or crawling: only full alerts make a sound.
        if inc.level < .alert, let v = location?.speed, v >= 0, v < config.quietBelowSpeed { return nil }
        // A known spot (station lot, usual parked cruiser): logged, not spoken.
        if let l = learning.lockout(at: location ?? inc.location, emitters: learningEmitters(inc), categories: inc.categories) {
            if inc.suppressedReason == nil { inc.suppressedReason = "Known spot: \(l.note)"; incidents[id] = inc }
            return nil
        }
        // A fixed camera is announced once per device per week.
        let cameraOnly = inc.categories.allSatisfy { $0.isFixed }
        if cameraOnly {
            if announcedCameras.contains(trigger.emitterKey) || learning.isKnownCamera(trigger.emitterKey, at: now) { return nil }
            announcedCameras.insert(trigger.emitterKey)
        }

        let peak = encounters(in: inc).map(\.peakRSSI).max() ?? trigger.peakRSSI
        inc.alertedLevel = inc.level
        if inc.level >= .caution { inc.spokenBand = max(inc.spokenBand ?? 0, Self.distanceBand(peak)) }
        incidents[id] = inc
        lastAudibleAt = now
        for e in encounters(in: inc) { lastAlertByEmitter[e.emitterKey] = (now, inc.level) }

        let speech: String?
        switch inc.level {
        case .alert, .caution: speech = "\(inc.headline), \(Self.distanceWord(peak))."
        case .info: speech = cameraOnly ? "Camera ahead." : nil
        case .none: speech = nil
        }
        return AlertDecision(incidentID: id, level: inc.level, speech: speech)
    }
}
