import Foundation
import Testing
@testable import WatcherCore

/// Loads a fixture TSV as (seconds, sighting) pairs.
func fixtureSightings(_ name: String, start: Date = Date(timeIntervalSince1970: 1_000_000)) throws -> [Sighting] {
    let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "tsv")!
    var out: [Sighting] = []
    for row in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
        let parts = row.split(separator: "\t", maxSplits: 1)
        guard parts.count == 2, let secs = Double(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
        let t = start.addingTimeInterval(secs)
        switch DongleCodec.decode(String(parts[1])) {
        case .ble(let r): out.append(Sighting.from(r, at: t))
        case .wifi(let w): out.append(Sighting.from(w, at: t))
        default: break
        }
    }
    return out
}

let moving = GeoPoint(latitude: 37.0, longitude: -122.0, speed: 15)

@Suite struct EngineTests {
    @Test func homeReplayMakesNoAlerts() throws {
        var engine = DetectionEngine()
        var alerts = 0
        for file in ["ble-scan-raw", "ble-wifi-both-raw"] {
            for s in try fixtureSightings(file) {
                for e in engine.ingest(s, location: moving, learning: LearningState()) {
                    if case .alert = e { alerts += 1 }
                }
            }
        }
        #expect(alerts == 0)
        #expect(engine.incidents.isEmpty)
        #expect(engine.devices.devices.count > 40)
    }

    /// Made-up scene: home capture plus a spliced Axon Signal Vehicle advert every 2 s and a Cradlepoint AP.
    @Test func patrolCarSceneAlertsOnce() throws {
        var engine = DetectionEngine()
        let home = try fixtureSightings("ble-scan-raw")
        let t0 = home.first!.time
        var injected: [Sighting] = []
        for k in 0..<20 {
            injected.append(Adverts.ble(Adverts.signalVehicle(), address: "D4:11:22:33:44:55", rssi: -70 + k, at: t0.timeIntervalSince1970 + 5 + Double(k) * 2))
        }
        injected.append(Adverts.wifi("IBR900-a1b", "00:30:44:12:34:56", ch: 44, rssi: -72, at: t0.timeIntervalSince1970 + 8))
        let all = (home + injected).sorted { $0.time < $1.time }
        var alerts: [AlertDecision] = []
        for s in all {
            for e in engine.ingest(s, location: moving, learning: LearningState()) {
                if case .alert(let d) = e { alerts.append(d) }
            }
        }
        // First warning at -70 (nearby), then once more as it climbs past -60.
        #expect(alerts.count == 2)
        #expect(alerts.first?.level == .alert)
        #expect(alerts.first?.speech?.hasPrefix("Possible police vehicle") == true)
        #expect(alerts.last?.speech?.hasSuffix("now close.") == true)
        #expect(engine.incidents.count == 1)
        let inc = engine.incidents.values.first!
        #expect(inc.encounterIDs.count == 2)   // Signal Vehicle + router joined the same scene
        #expect(inc.probability > 0.8)
    }

    @Test func aRuleConfirmedFiveTimesDropsPossible() {
        func speech(confirmed: Double, falseAlarm: Double = 0) -> String? {
            var learning = LearningState()
            var c = LearningState.Counts()
            c.confirmed = confirmed; c.falseAlarm = falseAlarm
            learning.signatureCounts["axon-fleet-hub-5ghz"] = c
            learning.signatureCounts["axon-oui"] = c
            var engine = DetectionEngine()
            var said: [String] = []
            for k in 0..<3 {
                for e in engine.ingest(Adverts.wifi("", "00:25:DF:0E:01:3B", ch: 153, rssi: -75, at: 1_800_000_000 + Double(k) * 5),
                                       location: moving, learning: learning) {
                    if case .alert(let d) = e, let t = d.speech { said.append(t) }
                }
            }
            return said.first
        }
        #expect(speech(confirmed: 4)?.hasPrefix("Possible police vehicle") == true)
        #expect(speech(confirmed: 5)?.hasPrefix("Police vehicle") == true)
        #expect(speech(confirmed: 6, falseAlarm: 1)?.hasPrefix("Possible police vehicle") == true)
    }

    @Test func routerAloneIsLoggedNotAlerted() {
        var engine = DetectionEngine()
        let events = engine.ingest(Adverts.wifi("IBR900-a1b", "00:30:44:12:34:56", ch: 44), location: moving, learning: LearningState())
        #expect(!events.contains { if case .alert = $0 { return true }; return false })
        #expect(engine.incidents.values.first?.level == AlertLevel.none)
    }

    @Test func sameDeviceLaterDoesNotRealertWithinCooldown() {
        var engine = DetectionEngine()
        var count = 0
        for t in [0.0, 200, 400] {   // three separate passes, 200 s apart (> encounter gap)
            for e in engine.ingest(Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:01", at: t), location: moving, learning: LearningState()) {
                if case .alert = e { count += 1 }
            }
            engine.expire(now: Date(timeIntervalSince1970: t + 150))
        }
        #expect(count == 1)
        #expect(engine.incidents.count == 3)
    }

    @Test func secondDeviceRaisesLevelAndRealerts() {
        var engine = DetectionEngine()
        var levels: [AlertLevel] = []
        // Signal trigger with a serial (tier 3 → p 0.6 → caution), then a body cam 30 s later (tier 4): same scene.
        let trigger = Adverts.ad([Adverts.flags, [0x16, 0x6C, 0xFE] + Array("X21ABC99".utf8)])
        for e in engine.ingest(Adverts.ble(trigger, address: "C1:00:00:00:00:02", at: 0), location: moving, learning: LearningState()) {
            if case .alert(let d) = e { levels.append(d.level) }
        }
        for e in engine.ingest(Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:03", at: 30), location: moving, learning: LearningState()) {
            if case .alert(let d) = e { levels.append(d.level) }
        }
        #expect(levels == [.caution, .alert])
    }

    @Test func parkedSpeedSilencesCautionButNotAlert() {
        let parked = GeoPoint(latitude: 37, longitude: -122, speed: 0)
        var engine = DetectionEngine()
        let trigger = Adverts.ad([Adverts.flags, [0x16, 0x6C, 0xFE] + Array("X21ABC99".utf8)])
        let quiet = engine.ingest(Adverts.ble(trigger, address: "C1:00:00:00:00:04"), location: parked, learning: LearningState())
        #expect(!quiet.contains { if case .alert = $0 { return true }; return false })
        let loud = engine.ingest(Adverts.ble(Adverts.signalVehicle(), address: "C1:00:00:00:00:05", at: 25), location: parked, learning: LearningState())
        #expect(loud.contains { if case .alert = $0 { return true }; return false })
    }

    @Test func cameraAnnouncedOncePerDrive() {
        var engine = DetectionEngine()
        var speech: [String?] = []
        for t in [0.0, 300, 900] {
            for e in engine.ingest(Adverts.wifi("Flock-A1B2C3", "B4:1E:52:A1:B2:C3", ch: 6, at: t), location: moving, learning: LearningState()) {
                if case .alert(let d) = e { speech.append(d.speech) }
            }
            engine.expire(now: Date(timeIntervalSince1970: t + 200))
        }
        #expect(speech == ["Camera ahead."])
    }

    @Test func mutedDeviceIsIgnored() {
        var learning = LearningState()
        learning.muted.insert("ble:C1:00:00:00:00:06")
        var engine = DetectionEngine()
        let events = engine.ingest(Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:06"), location: moving, learning: learning)
        #expect(events.isEmpty)
        #expect(engine.devices.devices["ble:C1:00:00:00:00:06"] != nil)   // still in the device log
    }
}

extension LearningState {
    mutating func apply(_ label: Verdict, previous: Verdict?, incidentID: UUID, signatureIDs: [String], emitterKeys: [String], at: Date,
                        police: Bool = false, location: GeoPoint? = nil) {
        apply(label, previous: previous, incidentID: incidentID, signatureIDs: signatureIDs,
              emitters: emitterKeys.map { Emitter(key: $0, policeClass: police, publicAddress: true) },
              location: location, categories: police ? [.bodyCam] : [.router], at: at)
    }
}

@Suite struct LearningTests {
    let catalog = SignatureCatalog.bundled()

    @Test func priorsByTier() {
        let s = catalog.signature("axon-signal-vehicle")!
        #expect(abs(LearningState().probability(of: s) - 0.8) < 1e-9)
    }

    @Test func falseAlarmsLowerAndMuteNonPoliceAfterTwo() {
        var l = LearningState()
        let sig = catalog.signature("cradlepoint")!
        let before = l.probability(of: sig)
        l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: [sig.id], emitterKeys: ["wifi:A"], at: Date())
        #expect(l.probability(of: sig) < before)
        #expect(!l.muted.contains("wifi:A"))
        l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: [sig.id], emitterKeys: ["wifi:A"], at: Date())
        #expect(l.muted.contains("wifi:A"))
        l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: [sig.id], emitterKeys: ["wifi:B"], at: Date())
        #expect(l.probability(of: sig) < before)
    }

    @Test func learningMovesAtMostOneTier() {
        var l = LearningState()
        let sig = catalog.signature("axon-signal-vehicle")!   // tier 4, prior 0.8
        for _ in 0..<50 { l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: [sig.id], emitterKeys: [], at: Date()) }
        #expect(abs(l.probability(of: sig) - 0.6) < 1e-9)   // floor = tier-3 prior
    }

    @Test func policeDeviceFalseTwiceMakesLockoutNotMute() {
        var l = LearningState()
        let here = GeoPoint(latitude: 37.4, longitude: -122.1)
        for _ in 0..<2 {
            l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: ["axon-bwc-tag"], emitterKeys: ["ble:P"], at: Date(), police: true, location: here)
        }
        #expect(!l.muted.contains("ble:P"))
        let p = [LearningState.Emitter(key: "ble:P", policeClass: true, publicAddress: true)]
        let other = [LearningState.Emitter(key: "ble:Z", policeClass: true, publicAddress: true)]
        #expect(l.lockout(at: here, emitters: p, categories: [.bodyCam]) != nil)
        #expect(l.lockout(at: here, emitters: other, categories: [.bodyCam]) == nil)   // another cruiser still alerts
        #expect(l.lockout(at: GeoPoint(latitude: 37.5, longitude: -122.1), emitters: p, categories: [.bodyCam]) == nil)
    }

    @Test func parkedLabelLocksTheSpotWithoutLearning() {
        var l = LearningState()
        let here = GeoPoint(latitude: 37.4, longitude: -122.1)
        let id = UUID()
        l.apply(.parked, previous: nil, incidentID: id, signatureIDs: ["axon-signal-vehicle"], emitterKeys: ["ble:Q"], at: Date(), police: true, location: here)
        #expect(l.signatureCounts.isEmpty)
        #expect(l.lockout(at: GeoPoint(latitude: 37.4005, longitude: -122.1005), emitters: [LearningState.Emitter(key: "ble:Q", policeClass: true, publicAddress: true)], categories: [.bodyCam]) != nil)   // neighbour cell
        l.apply(.unsure, previous: .parked, incidentID: id, signatureIDs: [], emitterKeys: ["ble:Q"], at: Date(), police: true, location: here)
        #expect(l.lockouts.isEmpty)
    }

    @Test func relabelUndoesPrevious() {
        var l = LearningState()
        let id = UUID()
        l.apply(.confirmed, previous: nil, incidentID: id, signatureIDs: ["axon-oui"], emitterKeys: ["ble:B"], at: Date(), police: true)
        #expect(l.isWatched("ble:B", at: Date()))
        l.apply(.falseAlarm, previous: .confirmed, incidentID: id, signatureIDs: ["axon-oui"], emitterKeys: ["ble:B"], at: Date(), police: true)
        #expect(!l.isWatched("ble:B", at: Date()))
        #expect(l.signatureCounts["axon-oui"]?.confirmed == 0)
        #expect(l.signatureCounts["axon-oui"]?.falseAlarm == 1)
        #expect(l.history.count == 1)
    }

    @Test func oneLabelDoesNotSwingTooFar() {
        var l = LearningState()
        let sig = catalog.signature("axon-signal-vehicle")!
        l.apply(.falseAlarm, previous: nil, incidentID: UUID(), signatureIDs: [sig.id], emitterKeys: ["ble:C"], at: Date())
        #expect(l.probability(of: sig) > 0.70)   // 16/21: one label can't drop it below the alert threshold
    }

    @Test func itsMineMutes() {
        var l = LearningState()
        l.apply(.mine, previous: nil, incidentID: UUID(), signatureIDs: ["axon-oui"], emitterKeys: ["ble:D"], at: Date())
        #expect(l.muted.contains("ble:D"))
        #expect(l.signatureCounts.isEmpty)
    }
}

@Suite struct NegativeReplayTests {
    func alerts(_ sightings: [Sighting], learning: LearningState = LearningState(), location: GeoPoint = moving) -> [AlertDecision] {
        var engine = DetectionEngine()
        var out: [AlertDecision] = []
        for s in sightings.sorted(by: { $0.time < $1.time }) {
            for e in engine.ingest(s, location: location, learning: learning) { if case .alert(let d) = e { out.append(d) } }
        }
        return out
    }

    @Test func idoWatchWithNameInScanResponseNeverAlerts() {
        // The watch sends its 0x034D payload (starting with its own address) and, in another report, its name.
        let addr = "C3:11:22:33:44:55"
        let payload: [UInt8] = [0xC3, 0x11, 0x22, 0x33, 0x44, 0x55, 0x58, 0x38, 0x37]
        let adv = Adverts.ad([Adverts.flags, Adverts.mfg(0x034D, payload)])
        let scanResp = Adverts.ad([Adverts.name("ID115"), [0x03, 0xF0, 0x0A]])
        #expect(alerts([Adverts.ble(adv, address: addr, at: 0), Adverts.ble(scanResp, address: addr, at: 1),
                        Adverts.ble(adv, address: addr, at: 3)]).isEmpty)
    }

    @Test func spoofSerialNeverAlerts() {
        #expect(alerts([Adverts.ble(Adverts.signalVehicle("X87002FP4"), at: 0)]).allSatisfy { $0.level < .caution })
    }

    @Test func routerWithManySiblingNetworksIsNotACombo() {
        var s: [Sighting] = []
        for (i, b) in ["00:30:44:12:34:56", "02:30:44:12:34:56", "06:30:44:12:34:56", "0A:30:44:12:34:56"].enumerated() {
            s.append(Adverts.wifi("IBR900-a1b", b, ch: 44, at: Double(i)))
        }
        #expect(alerts(s).isEmpty)
    }

    @Test func oneAxonBoxWithTwoRadiosIsNotACombo() {
        // A unit's BLE and WiFi addresses differ by one: same box, no combo bonus.
        var engine = DetectionEngine()
        _ = engine.ingest(Adverts.ble(Adverts.ad([Adverts.flags]), address: "00:25:DF:10:00:01", type: 0, at: 0), location: moving, learning: LearningState())
        _ = engine.ingest(Adverts.wifi("x", "00:25:DF:10:00:00", ch: 6, at: 1), location: moving, learning: LearningState())
        let inc = engine.incidents.values.first!
        #expect(abs(inc.probability - 0.6) < 0.01)   // tier-3 prior, no bonus
        #expect(inc.headline == "Axon device nearby")
    }

    @Test func ownBondedDevicesAreIgnored() {
        #expect(alerts([Adverts.ble(Adverts.bodyCam, address: "00:25:DF:10:00:09", type: 2, at: 0)]).isEmpty)
    }

    @Test func bareTaserUUIDIsContextOnly() {
        let bare = Adverts.ad([Adverts.flags, [0x16, 0x6B, 0xFE]])
        #expect(alerts([Adverts.ble(bare, at: 0)]).isEmpty)
    }

    @Test func stationLotAtAKnownSpotIsQuiet() {
        var l = LearningState()
        let station = GeoPoint(latitude: 37.4, longitude: -122.1, speed: 10)
        l.apply(.parked, previous: nil, incidentID: UUID(), signatureIDs: [], emitters: [], location: station,
                categories: [.vehicle, .bodyCam, .axon, .policeVideo], at: Date())
        var lot: [Sighting] = []
        for k in 0..<20 {
            lot.append(Adverts.ble(Adverts.signalVehicle("X87LOT\(String(format: "%03d", k))"), address: String(format: "C5:00:00:00:00:%02X", k), at: Double(k)))
            lot.append(Adverts.ble(Adverts.bodyCam, address: String(format: "C6:00:00:00:00:%02X", k), at: Double(k) + 0.5))
        }
        #expect(alerts(lot, learning: l, location: station).isEmpty)
        #expect(!alerts(lot, learning: LearningState(), location: station).isEmpty)   // elsewhere it would alert
    }

    @Test func incidentsDoNotChainForever() {
        var engine = DetectionEngine()
        // A police-class device every 50 s for 10 minutes: incidents are capped at 3 minutes.
        for k in 0..<12 {
            _ = engine.ingest(Adverts.ble(Adverts.bodyCam, address: String(format: "C7:00:00:00:00:%02X", k), at: Double(k) * 50),
                              location: moving, learning: LearningState())
        }
        #expect(engine.incidents.count >= 3)
    }
}

/// Highway 99, 2026-12-07: a Sheriff's car passed showing only its Cradlepoint, named "U110-TCSO".
@Suite struct AgencyRouterTests {
    let m = SignatureMatcher()
    func named(_ ssid: String, _ bssid: String = "00:30:44:0E:02:2D") -> Bool {
        m.match(Adverts.wifi(ssid, bssid, ch: 6)).contains { $0.id == "fleet-router-agency-ssid" }
    }

    @Test func policeNamesOnAFleetRouterMatch() {
        for s in ["U110-TCSO", "DPD-Unit", "LAPD 12", "SFPD", "MCSO_204", "CHP-4410", "Sheriff Unit 7", "PatrolCar3", "fresno police"] {
            #expect(named(s), "\(s)")
        }
        #expect(named("TCSO", "00:14:3E:0E:03:B0"))   // Sierra AirLink too
    }

    @Test func otherFleetNamesDoNot() {
        // All heard on the same two drives.
        for s in ["FUSD-Bus", "TCFWIFI", "R980-c41", "IBR900-224", "R1900-225-5g", "TeslaWiFi_Mercury", "axis", "AA557",
                  "R920-2024-5g", "", "Espresso", "pd-guest", "SOPHIA", "ISO9001"] {
            #expect(!named(s), "\(s)")
        }
    }

    @Test func aPoliceNameOnAHomeRouterDoesNot() {
        #expect(!named("U110-TCSO", "AC:8F:A9:0E:04:64"))
        #expect(!named("SO-Branch_Guest", "2A:3F:0B:D4:0C:E7"))   // SiteOne, heard at 6:56
    }

    @Test func theSheriffsCarAlertsOnItsOwn() {
        var engine = DetectionEngine()
        let events = engine.ingest(Adverts.wifi("U110-TCSO", "00:30:44:0E:02:2D", ch: 6, rssi: -73), location: moving,
                                   learning: LearningState())
        let alert = events.compactMap { if case .alert(let d) = $0 { return d }; return nil }.first
        #expect(alert?.level == .alert)
        #expect(alert?.speech?.hasPrefix("Possible police vehicle") == true)
    }
}

/// After the first police warning, a stronger signal from the same device is said once per distance band.
@Suite struct GettingCloserTests {
    /// Feeds one police router at the given (seconds, rssi) and returns what was said.
    func said(_ steps: [(Double, Int)], ssid: String = "U110-TCSO", bssid: String = "00:30:44:0E:02:2D") -> [String] {
        var engine = DetectionEngine()
        var out: [String] = []
        for (t, r) in steps {
            for e in engine.ingest(Adverts.wifi(ssid, bssid, ch: 6, rssi: r, at: t), location: moving, learning: LearningState()) {
                if case .alert(let d) = e { out.append(d.speech ?? "") }
            }
        }
        return out
    }

    @Test func distantThenNearbyThenClose() {
        #expect(said([(0, -90), (25, -85), (50, -72), (60, -70), (80, -58), (100, -55)]) == [
            "Possible police vehicle, distant.",
            "Possible police vehicle, now nearby.",
            "Possible police vehicle, now close.",
        ])
    }

    @Test func alreadyCloseSaysNothingMore() {
        #expect(said([(0, -55), (30, -50), (60, -45)]) == ["Possible police vehicle, close."])
    }

    @Test func fadingAwaySaysNothingMore() {
        #expect(said([(0, -70), (30, -80), (60, -90)]) == ["Possible police vehicle, nearby."])
    }

    @Test func tooSoonAfterTheLastWarningWaitsForTheNextSighting() {
        // At 5 s it's too soon (10 s gap); the 15 s sighting says it.
        #expect(said([(0, -90), (5, -58), (15, -57)]) == [
            "Possible police vehicle, distant.",
            "Possible police vehicle, now close.",
        ])
    }

    /// Highway 99, 2026-12-07 06:53: the Sheriff's car's second radio came in 16 s after the first warning, then faded.
    @Test func theSheriffsCarOn99SaysNowNearby() {
        var engine = DetectionEngine()
        var out: [String] = []
        let steps: [Sighting] = [
            Adverts.wifi("U110-TCSO", "00:30:44:0E:02:2E", ch: 6, rssi: -92, at: 0),
            Adverts.wifi("U110-TCSO", "00:30:44:0E:02:2D", ch: 6, rssi: -73, at: 16),
            Adverts.wifi("U110-TCSO", "00:30:44:0E:02:2D", ch: 6, rssi: -90, at: 21),
        ]
        for s in steps {
            for e in engine.ingest(s, location: moving, learning: LearningState()) {
                if case .alert(let d) = e { out.append(d.speech ?? "") }
            }
        }
        #expect(out == ["Possible police vehicle, distant.", "Possible police vehicle, now nearby."])
    }

    @Test func aBusRouterGettingCloserSaysNothing() {
        var engine = DetectionEngine()
        var out: [String] = []
        let steps: [Sighting] = [
            Adverts.wifi("U110-TCSO", "00:30:44:0E:02:2D", ch: 6, rssi: -90, at: 0),
            Adverts.wifi("FUSD-Bus", "00:30:44:0E:05:E1", ch: 6, rssi: -80, at: 25),
            Adverts.wifi("FUSD-Bus", "00:30:44:0E:05:E1", ch: 6, rssi: -55, at: 50),
        ]
        for s in steps {
            for e in engine.ingest(s, location: moving, learning: LearningState()) {
                if case .alert(let d) = e { out.append(d.speech ?? "") }
            }
        }
        #expect(out == ["Possible police vehicle, distant."])
    }
}

/// Axon's Fleet setup guide names each car's router "<car number>-5g" and turns 2.4 GHz off.
@Suite struct CarNumberRouterTests {
    let m = SignatureMatcher()
    func hit(_ ssid: String, _ bssid: String = "00:30:44:12:34:56", ch: Int = 116) -> Bool {
        m.match(Adverts.wifi(ssid, bssid, ch: ch)).contains { $0.id == "fleet-router-vehicle-number-5g" }
    }

    @Test func carNumbersOnAFleetRouterMatch() {
        for s in ["8554-5g", "Axon12-5g", "AXON7-5G", "204-5g", "12345-5g"] { #expect(hit(s), "\(s)") }
        #expect(hit("8554-5g", "00:14:3E:0E:06:A0", ch: 149))   // Sierra AirLink too
    }

    @Test func otherNamesDoNot() {
        // Heard on our drives: default Cradlepoint names with -5g, and a home router.
        for s in ["R1900-225-5g", "IBR900-26e-5g", "R980-515-5g", "R920-2024-5g", "Bhouse87-5g", "12-5g", "123456-5g", "8554"] {
            #expect(!hit(s), "\(s)")
        }
    }

    @Test func notOnAHomeRouterOr24GHz() {
        #expect(!hit("8554-5g", "AC:8F:A9:0E:04:64"))
        #expect(!hit("8554-5g", ch: 6))
    }

    @Test func itWarnsOnItsOwn() {
        var engine = DetectionEngine()
        let said = engine.ingest(Adverts.wifi("8554-5g", "00:30:44:12:34:56", ch: 116, rssi: -80), location: moving,
                                 learning: LearningState())
            .compactMap { if case .alert(let d) = $0 { return d }; return nil }.first
        #expect(said != nil)
        #expect(said?.speech?.hasPrefix("Possible police vehicle") == true)
    }
}

@Suite struct ChannelPlanTests {
    @Test func homeFocusChecksPoliceChannelsMostScansAndSweepsTheRest() {
        var plan = WiFiChannelPlan()
        plan.focused = true
        var seen: [Int: [Int]] = [:]
        for n in 0..<24 {
            let chs = plan.next()
            #expect(chs.count == WiFiChannelPlan.perScan)
            for c in chs { seen[c, default: []].append(n) }
        }
        for c in WiFiChannelPlan.focus { #expect((seen[c]?.count ?? 0) == 20, "\(c)") }    // 5 of every 6
        // Every other channel at least once in 24 scans (about 2 minutes).
        for c in WiFiChannelPlan.dfs + WiFiChannelPlan.rest { #expect(seen[c] != nil, "\(c)") }
        // Back to the normal plan outside.
        plan.focused = false
        #expect(plan.next().count == WiFiChannelPlan.perScan)
    }

    @Test func eachScanIsEightDifferentChannelsWith1611() {
        var plan = WiFiChannelPlan()
        for _ in 0..<200 {
            let chs = plan.next()
            #expect(chs.count == WiFiChannelPlan.perScan)
            #expect(Set(chs).count == chs.count)
            #expect(Array(chs.prefix(3)) == [1, 6, 11])
        }
    }

    /// Longest wait, in scans, between visits to each channel over a long run.
    func longestGaps() -> [Int: Int] {
        var plan = WiFiChannelPlan()
        var last: [Int: Int] = [:], gap: [Int: Int] = [:]
        for n in 0..<400 {
            for c in plan.next() {
                if let l = last[c] { gap[c] = max(gap[c] ?? 0, n - l) }
                last[c] = n
            }
        }
        return gap
    }

    @Test func everyUSChannelComesRound() {
        let gap = longestGaps()
        let all = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 36, 40, 44, 48, 52, 56, 60, 64,
                   100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144, 149, 153, 157, 161, 165]
        for c in all { #expect(gap[c] != nil, "channel \(c) never scanned") }
        // About 5 s a scan.
        for c in WiFiChannelPlan.upper { #expect(gap[c]! <= 3, "\(c)") }     // ~12 s
        for c in WiFiChannelPlan.dfs { #expect(gap[c]! <= 5, "\(c)") }       // ~22 s
        for c in WiFiChannelPlan.rest { #expect(gap[c]! <= 64, "\(c)") }     // ~5 min
    }

    @Test func theCommandCarriesTheChannels() {
        var plan = WiFiChannelPlan()
        let line = DongleCommand.wifiScanQuick(channels: plan.next(), id: 3).line
        #expect(line.contains("1,6,11,149,157,100,104,108"))
    }
}
