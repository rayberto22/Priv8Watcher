import Foundation
import Testing
@testable import WatcherCore

import CryptoKit

@Suite struct PrivacyTests {
    @Test func trimKeepsMatchesAndWindowsAndHashesTheRest() {
        var log = DeviceLog()
        let key = SymmetricKey(size: .bits256)
        let t = Date(timeIntervalSince1970: 1000)
        // A random-address phone far from any incident, a home router far away, a device near a mark, a match.
        log.record(Adverts.ble(Adverts.ad([Adverts.flags, Adverts.mfg(0x004C, [1, 2])]), address: "6B:00:00:00:00:01", type: 1, at: 1000),
                   location: moving, signatureIDs: [], vendor: nil)
        log.record(Adverts.wifi("MyHome", "98:DE:D0:00:00:01", ch: 1, at: 1001), location: moving, signatureIDs: [], vendor: "TP-LINK")
        log.record(Adverts.ble(Adverts.ad([Adverts.flags]), address: "6B:00:00:00:00:02", type: 1, at: 1500), location: moving, signatureIDs: [], vendor: nil)
        log.record(Adverts.ble(Adverts.bodyCam, address: "6B:00:00:00:00:03", type: 1, at: 1002), location: moving, signatureIDs: ["axon-bwc-tag"], vendor: nil)
        log.trim(before: t.addingTimeInterval(1000), protecting: [t.addingTimeInterval(460)...t.addingTimeInterval(560)], key: key)
        #expect(log.devices["ble:6B:00:00:00:00:01"] == nil)
        #expect(log.shapes.values.contains { $0.shape.hasPrefix("c:004C") && $0.count == 1 })
        let router = log.devices.values.first { $0.vendor == "TP-LINK" }!
        #expect(router.redacted == true && router.ssid?.hasPrefix("h-") == true && router.address == "98:DE:D0:…" && router.maxLocation == nil)
        #expect(log.devices["ble:6B:00:00:00:00:02"] != nil)   // inside a protected window: kept in full
        #expect(log.devices["ble:6B:00:00:00:00:03"] != nil)   // matched: kept in full
    }
}

@Suite struct StoreTests {
    @Test func roundTripDriveAndLearning() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watcher-test-\(UUID().uuidString)")
        let store = DriveStore(root: root)
        var engine = DetectionEngine()
        _ = engine.ingest(Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:09"), location: moving, learning: LearningState())
        let rec = DriveRecord(start: Date(timeIntervalSince1970: 0))
        try await store.save(DriveSnapshot(record: rec, encounters: Array(engine.encounters.values),
                                           incidents: Array(engine.incidents.values), devices: engine.devices,
                                           track: [TrackPoint(t: Date(timeIntervalSince1970: 1), lat: 1, lon: 2, speed: 3)]))
        let back = try await store.load(rec.id)
        #expect(back.record == rec)
        #expect(back.incidents.count == 1)
        #expect(back.encounters.first?.signatureIDs.contains("axon-bwc-tag") == true)
        #expect(back.devices.devices.count == 1)
        #expect(await store.drives().map(\.id) == [rec.id])

        var l = LearningState()
        l.muted.insert("ble:X")
        try await store.saveLearning(l)
        #expect(await store.loadLearning() == l)
        let url = try await store.exportFile(rec.id)
        #expect(FileManager.default.fileExists(atPath: url.path))
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite struct DeviceLogCapTests {
    @Test func aMatchedDeviceIsKeptWhenTheLogIsFull() {
        var log = DeviceLog(cap: 2)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func wifi(_ n: Int) -> Sighting {
            Sighting(time: t, medium: .wifi, address: String(format: "00:11:22:33:44:%02X", n), rssi: -60, ssid: "net\(n)", channel: 6)
        }
        log.record(wifi(1), location: nil, signatureIDs: [], vendor: nil)
        log.record(wifi(2), location: nil, signatureIDs: [], vendor: nil)
        log.record(wifi(3), location: nil, signatureIDs: [], vendor: nil)          // full: only counted
        #expect(log.devices.count == 2 && log.overflow == 1)
        log.record(wifi(4), location: nil, signatureIDs: ["some-rule"], vendor: nil)   // matched: kept anyway
        #expect(log.devices[wifi(4).emitterKey]?.signatureIDs == ["some-rule"])
        #expect(log.overflow == 1)
    }
}

@Suite struct AuditFixTests {
    @Test func reducedExportHoldsNoFullAddress() throws {
        var log = DeviceLog()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        log.record(Sighting(time: t, medium: .wifi, address: "00:11:22:AA:BB:CC", rssi: -60, ssid: "HomeNet", channel: 6),
                   location: GeoPoint(latitude: 45.1234, longitude: -121.5678), signatureIDs: [], vendor: "Acme")
        log.record(Sighting(time: t, medium: .wifi, address: "00:30:44:DD:EE:FF", rssi: -60, ssid: "Fleet", channel: 6),
                   location: nil, signatureIDs: ["a-rule"], vendor: nil)
        let text = String(decoding: try JSONEncoder().encode(log.redactedForExport()), as: UTF8.self)
        #expect(!text.contains("AA:BB:CC") && !text.contains("HomeNet"))
        #expect(text.contains("00:30:44:DD:EE:FF"))   // a matched device is the point of the export
        #expect(log.redactedForExport().devices.count == 2)
    }

    @Test func wildNumbersFromTheDongleAreClamped() {
        guard case .ble(let r) = DongleCodec.decode(#"{"r":"ble.adv","a":"aa:bb:cc:dd:ee:ff","at":99,"rssi":-9223372036854775808,"c":1,"d":""}"#)
        else { Issue.record("not decoded"); return }
        #expect(r.rssi == -127 && r.addressType == 3)
        guard case .wifi(let w) = DongleCodec.decode(#"{"r":"wifi.net","s":"x","b":"aa:bb:cc:dd:ee:ff","ch":100000,"rssi":9223372036854775807}"#)
        else { Issue.record("not decoded"); return }
        #expect(w.rssi == 20 && w.channel == 255)
    }

    @Test func camerasOffTheGlobeAreDropped() throws {
        let json = """
        {"elements":[
          {"type":"node","id":1,"lat":1e30,"lon":-119.8,"tags":{"surveillance:type":"ALPR"}},
          {"type":"node","id":2,"lat":36.8,"lon":-119.8,"tags":{"surveillance:type":"ALPR","manufacturer":"Flock\\tSafety\\nx"}}
        ]}
        """
        let cams = try OverpassCameras.parse(Data(json.utf8))
        #expect(cams.map(\.id) == [2])
        #expect(cams[0].maker == "FlockSafetyx")
    }

    @Test func theMatchedAllowanceHasALimit() {
        var log = DeviceLog(cap: 1)
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<(DeviceLog.matchedAllowance + 50) {
            let a = String(format: "00:11:22:%02X:%02X:%02X", (i >> 16) & 255, (i >> 8) & 255, i & 255)
            log.record(Sighting(time: t, medium: .wifi, address: a, rssi: -60), location: nil, signatureIDs: ["r"], vendor: nil)
        }
        #expect(log.devices.count == 1 + DeviceLog.matchedAllowance)
    }
}

@Suite struct FinishedDriveLockTests {
    @Test func theSummaryStaysReadableAndTheRestIsLockedOnceFinished() {
        for name in ["track.json", "incidents.json", "encounters.json", "devices.json", "marks.json", "raw.tsv"] {
            #expect(DriveStore.lock(forFile: name, finished: true) == .whileUnlocked)
            #expect(DriveStore.lock(forFile: name, finished: false) == .afterFirstUnlock)   // a running drive saves while locked
        }
        // The drive list, clean-up and the next drive's start read the summary on a locked phone.
        #expect(DriveStore.lock(forFile: "drive.json", finished: true) == .afterFirstUnlock)
        #expect(DriveStore.lock(forFile: "drive.json", finished: false) == .afterFirstUnlock)
    }

    @Test func aFinishedDriveStillSavesLoadsAndTakesALabel() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watcher-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DriveStore(root: root)
        var engine = DetectionEngine()
        _ = engine.ingest(Adverts.ble(Adverts.bodyCam, address: "C1:00:00:00:00:09"), location: moving, learning: LearningState())
        var rec = DriveRecord(start: Date(timeIntervalSince1970: 0))
        var snap = DriveSnapshot(record: rec, encounters: Array(engine.encounters.values),
                                 incidents: Array(engine.incidents.values), devices: engine.devices,
                                 track: [TrackPoint(t: Date(timeIntervalSince1970: 1), lat: 1, lon: 2, speed: 3)])
        try await store.save(snap)              // running
        rec.active = false
        rec.end = Date(timeIntervalSince1970: 60)
        snap.record = rec
        try await store.save(snap)              // the save that finishes it
        _ = await store.lockFinishedDrives()    // the launch sweep: must leave the drive readable here
        snap.incidents[0].label = .falseAlarm
        try await store.saveIncidents(snap.incidents, drive: rec.id)
        let back = try await store.load(rec.id)
        #expect(back.record == rec)
        #expect(back.incidents.first?.label == .falseAlarm)
        #expect(back.track.count == 1)
        #expect(await store.drives().map(\.id) == [rec.id])
        // No iOS file protection on a Mac: nothing to count.
        let state = await store.lockState(rec.id)
        #expect(state.locked == 0 && state.open == 0)
    }
}
