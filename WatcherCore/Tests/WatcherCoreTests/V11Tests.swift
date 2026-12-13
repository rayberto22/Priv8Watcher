import Foundation
import Testing
@testable import WatcherCore

/// A car driving north at 15 m/s from t = 0.
func driving(_ t: Double, speed: Double = 15) -> GeoPoint {
    GeoPoint(latitude: 37.0 + speed * t / 111_000, longitude: -122.0, speed: speed)
}

func alertsFrom(_ engine: inout DetectionEngine, _ s: Sighting, _ p: GeoPoint, _ l: LearningState = LearningState()) -> [AlertDecision] {
    engine.ingest(s, location: p, learning: l).compactMap { if case .alert(let d) = $0 { return d }; return nil }
}

@Suite struct PacingTests {
    @Test func policeCarStayingWithAMovingCarAlertsOnceMore() {
        var engine = DetectionEngine()
        var alerts: [AlertDecision] = []
        for t in stride(from: 0.0, through: 420, by: 5) {
            alerts += alertsFrom(&engine, Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", rssi: -70, at: t), driving(t))
            engine.expire(now: Date(timeIntervalSince1970: t))
        }
        #expect(alerts.count == 2)
        let pacing = alerts.last!
        #expect(pacing.speech?.contains("near you for 4 minutes") == true)
        let inc = engine.incidents[pacing.incidentID]!
        #expect(inc.pacing != nil)
        #expect((inc.pacing?.meters ?? 0) >= 1500)
    }

    @Test func twoDevicesInOneCarPaceOnce() {
        var engine = DetectionEngine()
        var alerts: [AlertDecision] = []
        for t in stride(from: 0.0, through: 600, by: 5) {
            alerts += alertsFrom(&engine, Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", at: t), driving(t))
            alerts += alertsFrom(&engine, Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:09", at: t + 1), driving(t + 1))
            engine.expire(now: Date(timeIntervalSince1970: t + 1))
        }
        #expect(alerts.filter { $0.speech?.contains("near you for") == true }.count == 1)
    }

    @Test func parkedNextToAPoliceCarIsNotPacing() {
        var engine = DetectionEngine()
        var alerts: [AlertDecision] = []
        let parked = GeoPoint(latitude: 37, longitude: -122, speed: 0)
        for t in stride(from: 0.0, through: 600, by: 5) {
            alerts += alertsFrom(&engine, Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", at: t), parked)
            engine.expire(now: Date(timeIntervalSince1970: t))
        }
        #expect(alerts.count == 1)
        #expect(engine.incidents.values.allSatisfy { $0.pacing == nil })
    }

    @Test func routerAloneNeverPaces() {
        var engine = DetectionEngine()
        var alerts: [AlertDecision] = []
        for t in stride(from: 0.0, through: 600, by: 5) {
            alerts += alertsFrom(&engine, Adverts.wifi("IBR900-a1b", "00:30:44:12:34:56", ch: 44, at: t), driving(t))
            engine.expire(now: Date(timeIntervalSince1970: t))
        }
        #expect(alerts.isEmpty)
    }

    @Test func longGapStartsTheClockAgain() {
        var engine = DetectionEngine()
        var alerts: [AlertDecision] = []
        for t in Array(stride(from: 0.0, through: 200, by: 5)) + Array(stride(from: 400.0, through: 600, by: 5)) {
            alerts += alertsFrom(&engine, Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", at: t), driving(t))
            engine.expire(now: Date(timeIntervalSince1970: t))
        }
        #expect(engine.incidents.values.allSatisfy { $0.pacing == nil })
        #expect(!alerts.contains { $0.speech?.contains("near you for") == true })
    }
}

@Suite struct SignalTraceTests {
    @Test func traceRecordsOnePointPerSecondAndSaysItPassed() {
        var engine = DetectionEngine()
        let rssi = [-90, -85, -80, -72, -65, -60, -66, -74, -82, -90]
        for (i, r) in rssi.enumerated() {
            _ = engine.ingest(Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", rssi: r, at: Double(i) * 2), location: moving, learning: LearningState())
            _ = engine.ingest(Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", rssi: r - 5, at: Double(i) * 2 + 0.3), location: moving, learning: LearningState())
        }
        let e = engine.encounters.values.first!
        #expect(e.rssiTrace?.count == 10)          // two readings per second collapse to the stronger one
        #expect(e.rssiTrace?.first?.r == -90)
        #expect(e.trend == "Rose, then faded: passed you")
    }

    @Test func longTracesAreThinned() {
        var e = Encounter(id: UUID(), emitterKey: "k", medium: .ble, address: "a", label: "l", vendor: nil,
                          firstSeen: Date(timeIntervalSince1970: 0), lastSeen: Date(timeIntervalSince1970: 0), sightings: 1,
                          peakRSSI: -60, lastRSSI: -60, peakLocation: nil, firstLocation: nil, lastLocation: nil,
                          signatureIDs: [], bestTier: 4, category: .vehicle, canAlertAlone: true, incidentID: nil, evidence: [])
        for s in 0..<5000 { e.addTrace(Date(timeIntervalSince1970: Double(s)), s == 301 ? -40 : -60) }
        let tr = e.rssiTrace ?? []
        #expect(tr.count <= 1200)
        #expect(tr.contains { $0.r == -40 })                    // the peak survives thinning
        let gaps = Set(zip(tr, tr.dropFirst()).map { $1.s - $0.s })
        #expect(gaps == [e.traceStep ?? 1])                     // evenly spaced, old and new alike
        #expect((tr.last?.s ?? 0) >= 4999 - (e.traceStep ?? 1))
    }
}

@Suite struct SeenVehicleTests {
    @Test func fireTruckCountsAsNotPoliceAndIsRecorded() throws {
        var l = LearningState()
        let id = UUID()
        l.apply(.falseAlarm, previous: nil, incidentID: id, signatureIDs: ["cradlepoint-ssid"],
                emitters: [.init(key: "wifi:00:30:44:12:34:56", policeClass: false, publicAddress: true)],
                location: moving, categories: [.router], at: Date(), seen: .fireTruck)
        #expect(l.signatureCounts["cradlepoint-ssid"]?.falseAlarm == 1)
        #expect(l.history.last?.seen == .fireTruck)
        // Relabel as plain "not police": counted once, type cleared.
        l.apply(.falseAlarm, previous: .falseAlarm, incidentID: id, signatureIDs: ["cradlepoint-ssid"],
                emitters: [.init(key: "wifi:00:30:44:12:34:56", policeClass: false, publicAddress: true)],
                location: moving, categories: [.router], at: Date())
        #expect(l.signatureCounts["cradlepoint-ssid"]?.falseAlarm == 1)
        #expect(l.history.last?.seen == nil)
        // Files from before these fields still load.
        let old = #"{"signatureCounts":{},"deviceFalseCounts":{},"muted":[],"watchlist":{},"knownCameras":{},"lockouts":[],"history":[]}"#
        let decoded = try JSONDecoder().decode(LearningState.self, from: Data(old.utf8))
        #expect(decoded.dismissedSpots == nil)
    }

    @Test func engineKeepsWhatWasSeen() {
        var engine = DetectionEngine()
        _ = engine.ingest(Adverts.wifi("IBR900-a1b", "00:30:44:12:34:56", ch: 44), location: moving, learning: LearningState())
        let id = engine.incidents.keys.first!
        engine.setLabel(.falseAlarm, seen: .ambulance, for: id)
        #expect(engine.incidents[id]?.seen == .ambulance)
        #expect(engine.incidents[id]?.label == .falseAlarm)
    }
}

@Suite struct KnownSpotTests {
    func hit(_ drive: UUID, day: Double, lat: Double = 37.0, label: Verdict? = nil, level: AlertLevel = .alert) -> DriveHits {
        let encID = UUID(), incID = UUID()
        let start = Date(timeIntervalSince1970: day * 86_400)
        let e = Encounter(id: encID, emitterKey: "ble:D4:11:22:33:44:55", medium: .ble, address: "D4:11:22:33:44:55", label: "x", vendor: nil,
                          firstSeen: start, lastSeen: start, sightings: 3, peakRSSI: -60, lastRSSI: -60, peakLocation: nil,
                          firstLocation: nil, lastLocation: nil, signatureIDs: ["axon-signal-vehicle"], bestTier: 4,
                          category: .vehicle, canAlertAlone: true, incidentID: incID, evidence: [])
        let i = Incident(id: incID, start: start, end: start, encounterIDs: [encID], level: level, probability: 0.9,
                         headline: "Possible police vehicle", alertedLevel: level, label: label,
                         location: GeoPoint(latitude: lat, longitude: -122.0), categories: [.vehicle],
                         scoringEncounterID: encID, suppressedReason: nil)
        return DriveHits(driveID: drive, start: start, incidents: [i], encounters: [e])
    }

    @Test func threeDrivesAtOneSpotMakeASuggestion() {
        let drives = [hit(UUID(), day: 1), hit(UUID(), day: 2, lat: 37.0003), hit(UUID(), day: 3), hit(UUID(), day: 4, lat: 37.1)]
        let s = KnownSpots.suggest(drives, learning: LearningState())
        #expect(s.count == 1)
        #expect(s.first?.driveCount == 3)
        #expect(s.first?.dates.count == 3)
        #expect(s.first?.emitterKeys == ["ble:D4:11:22:33:44:55"])
    }

    @Test func sameDriveTwiceOrNotPoliceDoesNotCount() {
        let d = UUID()
        let drives = [hit(d, day: 1), hit(d, day: 1), hit(UUID(), day: 2), hit(UUID(), day: 3, label: .falseAlarm)]
        #expect(KnownSpots.suggest(drives, learning: LearningState()).isEmpty)
        let quietOnes = [hit(UUID(), day: 1, level: .info), hit(UUID(), day: 2, level: .info), hit(UUID(), day: 3, level: .info)]
        #expect(KnownSpots.suggest(quietOnes, learning: LearningState()).isEmpty)
    }

    @Test func acceptingQuietsTheSpotAndDismissingHidesIt() {
        let drives = [hit(UUID(), day: 1), hit(UUID(), day: 2), hit(UUID(), day: 3)]
        var l = LearningState()
        let s = KnownSpots.suggest(drives, learning: l).first!
        l.quietSpot(s, at: Date())
        #expect(KnownSpots.suggest(drives, learning: l).isEmpty)
        let random = LearningState.Emitter(key: "ble:F1:00:00:00:00:01", policeClass: true, publicAddress: false)
        #expect(l.lockout(at: GeoPoint(latitude: 37.0, longitude: -122.0), emitters: [random], categories: [.vehicle]) != nil)

        var l2 = LearningState()
        l2.dismissSpot(s)
        #expect(KnownSpots.suggest(drives, learning: l2).isEmpty)
    }
}
