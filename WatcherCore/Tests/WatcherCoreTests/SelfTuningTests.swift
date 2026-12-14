import CryptoKit
import Foundation
import Testing
@testable import WatcherCore

@Suite struct SelfTuningTests {
    let key = SymmetricKey(size: .bits256)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let here = GeoPoint(latitude: 44.0, longitude: -121.0)
    /// Places well apart (tens of km), for marks of police cars around town.
    let spread = [GeoPoint(latitude: 44.0, longitude: -121.0), GeoPoint(latitude: 44.1, longitude: -121.2),
                  GeoPoint(latitude: 44.2, longitude: -121.4), GeoPoint(latitude: 44.3, longitude: -121.6)]
    let catalog = SignatureCatalog.bundled()

    func wifi(_ bssid: String, _ ssid: String, ch: Int, rssi: Int, at t: Date) -> Sighting {
        Sighting(time: t, medium: .wifi, address: bssid, rssi: rssi, ssid: ssid, channel: ch)
    }

    /// A drive: a passing hidden 5 GHz network from a fleet maker near the mark, a home router heard for ages,
    /// a phone hotspot, and the owner's own car heard on other drives too.
    func drive(markAt m: Date, police: String = "00:A0:D5:11:22:33") -> DeviceLog {
        var log = DeviceLog()
        for i in 0..<4 { log.record(wifi(police, "", ch: 149, rssi: -70 + i * 3, at: m.addingTimeInterval(-50 + Double(i) * 5)), location: here, signatureIDs: [], vendor: "Sierra Wireless") }
        for i in 0..<60 { log.record(wifi("AC:DB:48:01:02:03", "Garcia Family", ch: 6, rssi: -60, at: m.addingTimeInterval(-900 + Double(i) * 20)), location: here, signatureIDs: [], vendor: "ARRIS") }
        log.record(wifi("A6:11:22:33:44:55", "Jen’s iPhone", ch: 6, rssi: -55, at: m.addingTimeInterval(-20)), location: here, signatureIDs: [], vendor: nil)
        log.record(wifi("10:20:30:40:50:60", "MyCar", ch: 1, rssi: -50, at: m.addingTimeInterval(-10)), location: here, signatureIDs: [], vendor: nil)
        return log
    }

    @Test func ssidShapesGeneraliseNumbers() {
        #expect(SelfTuning.ssidShape("1234-5g") == #"(?i)^\d+-5g$"#)
        #expect(SelfTuning.ssidShape("U110-TCSO") == #"(?i)^U\d+-TCSO$"#)
        #expect(SelfTuning.ssidShape("Cottage") == nil)
        #expect(SelfTuning.ssidShape("Office-5G") == nil)   // the only number is the band
        let re = try! NSRegularExpression(pattern: SelfTuning.ssidShape("1234-5g")!)
        #expect(re.firstMatch(in: "88-5G", range: NSRange(location: 0, length: 5)) != nil)
    }

    @Test func passingFleetNetworkRanksFirstAndBackgroundIsLeftOut() {
        let m = Mark(time: t0, location: here)
        var memory = SelfTuningMemory()
        // The owner's car was heard on two other drives: it's background.
        let car = DeviceSummary(key: "wifi:10:20:30:40:50:60", medium: .wifi, address: "10:20:30:40:50:60", addressType: nil, vendor: nil,
                                name: nil, ssid: "MyCar", channel: 1, companyIDs: [], serviceUUIDs: [], firstSeen: t0, lastSeen: t0,
                                count: 1, maxRSSI: -50, maxLocation: nil, signatureIDs: [], sampleHex: nil)
        memory.seenDrives[SelfTuning.backgroundKey(car, key: key)] = 2
        let r = SelfTuning.report(for: m, devices: drive(markAt: t0), memory: memory,
                                  fleetPrefixes: SelfTuning.fleetPrefixes(catalog).union(["00A0D5"]), catalog: catalog, key: key)
        #expect(r.candidates.first?.address == "00:A0:D5:11:22:33")
        #expect(r.candidates.first?.isStrong == true)
        #expect(r.candidates.first?.title.contains("Hidden WiFi (5 GHz)") == true)
        #expect(!r.candidates.contains { $0.ssid == "Garcia Family" })   // heard for 20 minutes: fixed
        #expect(!r.candidates.contains { $0.ssid == "MyCar" })           // background
        #expect(!r.candidates.contains { $0.ssid == "Jen’s iPhone" })    // phone hotspot
    }

    @Test func sameCarNearTwoMarksBecomesADeviceRule() {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        let elsewhere = GeoPoint(latitude: 44.1, longitude: -121.2)
        for (n, (t, p)) in [(t0, here), (t0.addingTimeInterval(3 * 3600), elsewhere)].enumerated() {
            let m = Mark(time: t, location: p)
            let log = drive(markAt: t)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            #expect(SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key))
            if n == 0 { #expect(SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t).isEmpty) }
        }
        let rules = SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0)
        let device = rules.first { $0.kind == .device }
        #expect(device?.signature.tier == 4)
        #expect(device?.signature.match.address == ["00:A0:D5:11:22:33"])
        // Recognised again by the matcher, and nothing else is.
        var all = catalog
        all.signatures += rules.map(\.signature)
        #expect(all.problems().isEmpty)
        let matcher = SignatureMatcher(catalog: all)
        #expect(matcher.match(wifi("00:A0:D5:11:22:33", "", ch: 149, rssi: -70, at: t0)).contains { $0.id == device?.id })
        #expect(!matcher.match(wifi("00:A0:D5:11:22:34", "x", ch: 1, rssi: -70, at: t0)).contains { $0.id == device?.id })
        // Never made twice.
        #expect(SelfTuning.propose(memory: memory, existing: rules, catalog: catalog, at: t0).isEmpty)
    }

    @Test func kindOfGearNearThreeMarksInDifferentPlacesBecomesAPatternRule() {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        // Three different cars of the same kind, three days, three places.
        for (i, mac) in ["00:A0:D5:00:00:01", "00:A0:D5:00:00:02", "00:A0:D5:00:00:03"].enumerated() {
            let t = t0.addingTimeInterval(Double(i) * 86_400)
            let m = Mark(time: t, location: spread[i])
            let log = drive(markAt: t, police: mac)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        let rules = SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0)
        let pattern = rules.first { $0.kind == .pattern }
        #expect(pattern?.source == "wifi-oui:00A0D5|hidden|5")    // the most specific kind
        #expect(pattern?.signature.match.macPrefix == ["00A0D5"])
        #expect(pattern?.signature.match.ssidRegex == "^$")
        #expect(pattern?.signature.match.band == "5")
        #expect(pattern?.signature.tier == 3)
        #expect(rules.filter { $0.kind == .pattern }.count == 1)    // not also "anything from that maker"

        // Common away from marks too: no rule.
        var busy = memory
        busy.drives = 20
        busy.featureDrives["wifi-oui:00A0D5|hidden|5"] = 10
        busy.featureDrives["wifi-oui:00A0D5|hidden"] = 10
        busy.featureDrives["wifi-oui:00A0D5|5"] = 10
        busy.featureDrives["wifi-oui:00A0D5"] = 10
        #expect(SelfTuning.propose(memory: busy, existing: [], catalog: catalog, at: t0).allSatisfy { $0.kind == .device })
    }

    /// Marks the same car at two times and places; `unsure` says which marks were "Not sure".
    func twoMarks(unsure: [Bool]) -> SelfTuningMemory {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        let elsewhere = GeoPoint(latitude: 44.1, longitude: -121.2)
        for (i, (t, p)) in [(t0, here), (t0.addingTimeInterval(3 * 3600), elsewhere)].enumerated() {
            let m = Mark(time: t, location: p, unsure: unsure[i])
            let log = drive(markAt: t)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        return memory
    }

    @Test func notSureMarksCountHalfAndNeedASureOne() {
        let device: (SelfTuningMemory) -> Bool = { m in
            SelfTuning.propose(memory: m, existing: [], catalog: self.catalog, at: self.t0).contains { $0.kind == .device }
        }
        #expect(device(twoMarks(unsure: [false, true])))     // one sure, one not: learned
        var both = twoMarks(unsure: [true, true])
        #expect(!device(both))                               // two not-sure marks: not enough
        // Changed to sure later in Review: learned then.
        SelfTuning.setUnsure(false, mark: both.findings[0].markID, memory: &both)
        #expect(device(both))
    }

    @Test func notSureMarksAreSavedAndOldMarksAreSure() throws {
        let m = Mark(time: t0, location: here, unsure: true)
        let back = try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(m))
        #expect(back.isUnsure)
        let old = try JSONDecoder().decode(Mark.self, from: Data(#"{"id":"5AF824D3-C570-44A2-8E1E-7FE4A13FCBA0","time":0}"#.utf8))
        #expect(!old.isUnsure)
        #expect(!String(decoding: try JSONEncoder().encode(Mark(time: t0, location: nil)), as: UTF8.self).contains("unsure"))
    }

    @Test func threeNotSurePatternMarksAreNotEnough() {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        for (i, mac) in ["00:A0:D5:00:00:01", "00:A0:D5:00:00:02", "00:A0:D5:00:00:03", "00:A0:D5:00:00:04"].enumerated() {
            let t = t0.addingTimeInterval(Double(i) * 86_400)
            let m = Mark(time: t, location: spread[i], unsure: i > 0)   // one sure, three not sure: 2.5
            let log = drive(markAt: t, police: mac)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        #expect(!SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0).contains { $0.kind == .pattern })
        SelfTuning.setUnsure(false, mark: memory.findings[1].markID, memory: &memory)   // now 3
        #expect(SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0).contains { $0.kind == .pattern })
    }

    @Test func aRouterAtASpotMarkedTwiceIsNotLearnedAsACar() {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        for t in [t0, t0.addingTimeInterval(86_400)] {
            let m = Mark(time: t, location: here)
            let log = drive(markAt: t)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        #expect(!SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0).contains { $0.kind == .device })
    }

    @Test func homeNamesAndHomeRoutersDontLookLikePolice() {
        var log = DeviceLog()
        log.record(wifi("B4:20:46:00:00:01", "spin 2020", ch: 149, rssi: -60, at: t0), location: here, signatureIDs: [], vendor: "eero inc.")
        log.record(wifi("80:3F:5D:00:00:01", "North52", ch: 6, rssi: -60, at: t0), location: here, signatureIDs: [], vendor: "Winstars Technology Ltd")
        log.record(wifi("00:A0:D5:00:00:09", "U110", ch: 6, rssi: -60, at: t0), location: here, signatureIDs: [], vendor: nil)
        let r = SelfTuning.report(for: Mark(time: t0, location: here), devices: log, memory: SelfTuningMemory(),
                                  fleetPrefixes: [], catalog: catalog, key: key)
        #expect(!r.candidates.contains { $0.ssid == "spin 2020" && $0.isStrong })
        #expect(!r.candidates.contains { $0.ssid == "North52" && $0.isStrong })
        #expect(r.candidates.first?.ssid == "U110")
    }

    @Test func aStationMarkedOnThreeDaysTeachesNoPattern() {
        // A station next to a library: the building's WiFi is near every mark there, on any day.
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        for (i, mac) in ["00:A0:D5:00:00:01", "00:A0:D5:00:00:02", "00:A0:D5:00:00:03"].enumerated() {
            let t = t0.addingTimeInterval(Double(i) * 86_400)
            let m = Mark(time: t, location: here)
            let log = drive(markAt: t, police: mac)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        #expect(!SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0).contains { $0.kind == .pattern })
    }

    @Test func marksInTouchingCellsAreOnePlace() {
        // Just over one cell east: a different cell, but touching, so a spot on a cell edge still counts once.
        let next = GeoPoint(latitude: 44.0, longitude: -121.0 + 0.011)
        let a = Geohash.encode(latitude: here.latitude, longitude: here.longitude, precision: 6)
        let b = Geohash.encode(latitude: next.latitude, longitude: next.longitude, precision: 6)
        #expect(a != b)
        #expect(Geohash.touching(a, b))
        #expect(!Geohash.touching(a, Geohash.encode(latitude: 44.1, longitude: -121.2, precision: 6)))
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        for (t, p) in [(t0, here), (t0.addingTimeInterval(86_400), next)] {
            let m = Mark(time: t, location: p)
            let log = drive(markAt: t)
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        #expect(!SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0).contains { $0.kind == .device })
    }

    @Test func refusedRulesStayRefused() {
        var memory = SelfTuningMemory()
        let fleet = SelfTuning.fleetPrefixes(catalog).union(["00A0D5"])
        for i in 0..<3 {
            let t = t0.addingTimeInterval(Double(i) * 86_400)
            let m = Mark(time: t, location: spread[i])
            let log = drive(markAt: t, police: "00:A0:D5:00:00:0\(i)")
            let r = SelfTuning.report(for: m, devices: log, memory: memory, fleetPrefixes: fleet, catalog: catalog, key: key)
            SelfTuning.record(drive: UUID(), marks: [m], reports: [r], devices: log, memory: &memory, key: key)
        }
        memory.refused.insert("wifi-oui:00A0D5|hidden|5")
        let rules = SelfTuning.propose(memory: memory, existing: [], catalog: catalog, at: t0)
        #expect(!rules.contains { $0.source == "wifi-oui:00A0D5|hidden|5" })
    }

    @Test func aDriveCountsOnce() {
        var memory = SelfTuningMemory()
        let id = UUID()
        #expect(SelfTuning.record(drive: id, marks: [], reports: [], devices: drive(markAt: t0), memory: &memory, key: key))
        #expect(!SelfTuning.record(drive: id, marks: [], reports: [], devices: drive(markAt: t0), memory: &memory, key: key))
        #expect(memory.drives == 1)
    }

    @Test func falseAlarmsTurnALearnedRuleOff() {
        let c = MarkCandidate(key: "wifi:00:A0:D5:11:22:33", medium: .wifi, address: "00:A0:D5:11:22:33", vendor: "Sierra Wireless",
                              ssid: "", name: nil, channel: 149, peakRSSI: -60, firstSeen: t0, lastSeen: t0, score: 5, reasons: [],
                              features: [], publicAddress: true)
        var rules = [SelfTuning.deviceRule(for: c, at: t0)!]
        #expect(rules[0].signature.tier == 3)
        var learning = LearningState()
        learning.signatureCounts[rules[0].id] = .init()
        learning.signatureCounts[rules[0].id]!.falseAlarm = 1
        #expect(SelfTuning.turnDown(&rules, learning: learning).isEmpty)
        learning.signatureCounts[rules[0].id]!.falseAlarm = 2
        #expect(SelfTuning.turnDown(&rules, learning: learning).count == 1)
        #expect(!rules[0].enabled)
        #expect(rules[0].disabledReason?.contains("Not police") == true)
    }

    @Test func sharedRuleIsASignaturesEntryWithNoPlaces() throws {
        let c = MarkCandidate(key: "wifi:00:A0:D5:11:22:33", medium: .wifi, address: "00:A0:D5:11:22:33", vendor: "Sierra Wireless",
                              ssid: "", name: nil, channel: 149, peakRSSI: -60, firstSeen: t0, lastSeen: t0, score: 5, reasons: [],
                              features: [], publicAddress: true)
        let text = SelfTuning.shareText(SelfTuning.deviceRule(for: c, at: t0)!)
        #expect(text.contains("community-device-00a0d5112233"))
        let json = String(text[text.firstIndex(of: "{")!...])
        let s = try JSONDecoder().decode(Signature.self, from: Data(json.utf8))
        #expect(s.match.address == ["00:A0:D5:11:22:33"])
        #expect(!text.contains("44.0"))
    }

    @Test func learningFileWithoutSelfTuningStillLoads() throws {
        let old = #"{"signatureCounts":{},"deviceFalseCounts":{},"muted":[],"watchlist":{},"knownCameras":{},"lockouts":[],"history":[]}"#
        let l = try JSONDecoder().decode(LearningState.self, from: Data(old.utf8))
        #expect(l.learnedRules == nil && l.tuning == nil)
    }
}
