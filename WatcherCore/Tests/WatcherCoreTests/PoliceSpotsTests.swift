import Foundation
import Testing
@testable import WatcherCore

@Suite struct PoliceSpotsTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let spot = GeoPoint(latitude: 44.0, longitude: -121.0)

    func hit(_ p: GeoPoint, at t: Date, label: Verdict? = nil, level: AlertLevel = .alert) -> Incident {
        Incident(id: UUID(), start: t, end: t, encounterIDs: [], level: level, probability: 0.8, headline: "Possible police vehicle",
                 alertedLevel: level, label: label, location: p, categories: [.vehicle])
    }

    func drive(_ incidents: [Incident], marks: [Mark] = [], at t: Date) -> DriveHits {
        DriveHits(driveID: UUID(), start: t, incidents: incidents, encounters: [], marks: marks)
    }

    @Test func policeOnTwoDrivesMakeASpot() {
        let near = GeoPoint(latitude: 44.001, longitude: -121.0)   // ~110 m away
        let d1 = drive([hit(spot, at: t0)], at: t0)
        let d2 = drive([], marks: [Mark(time: t0 + 86_400, location: near)], at: t0 + 86_400)
        let once = PoliceSpots.spots(PoliceSpots.merge(kept: [], onDisk: [d1], now: t0))
        #expect(once.isEmpty)                                   // one drive: not a spot yet
        let all = PoliceSpots.merge(kept: [], onDisk: [d1, d2], now: t0 + 86_400)
        let spots = PoliceSpots.spots(all)
        #expect(spots.count == 1)
        #expect(spots.first?.drives == 2)
        #expect(spots.first?.marks == 1)
        // Muted: gone.
        #expect(PoliceSpots.spots(all, muted: [spot]).isEmpty)
    }

    @Test func notPoliceUnsureMarksAndQuietHitsDontCount() {
        let d1 = drive([hit(spot, at: t0, label: .falseAlarm), hit(spot, at: t0, level: .none)],
                       marks: [Mark(time: t0, location: spot, unsure: true)], at: t0)
        #expect(PoliceSpots.sightings(in: d1).isEmpty)
    }

    @Test func deletedDrivesKeepTheirSightingsFor180Days() {
        let d1 = drive([hit(spot, at: t0)], at: t0)
        let kept = PoliceSpots.merge(kept: [], onDisk: [d1], now: t0)
        #expect(PoliceSpots.merge(kept: kept, onDisk: [], now: t0 + 100 * 86_400).count == 1)
        #expect(PoliceSpots.merge(kept: kept, onDisk: [], now: t0 + 181 * 86_400).isEmpty)
        // A drive still on disk isn't counted twice.
        #expect(PoliceSpots.merge(kept: kept, onDisk: [d1], now: t0).count == 1)
    }

    @Test func warnsOnlyWhenDrivingTowardsIt() {
        let s = PoliceSpot(id: "x", center: spot, drives: 3, marks: 0, lastSeen: t0)
        // 500 m south, heading north at 20 m/s: ahead.
        var p = GeoPoint(latitude: 44.0 - 500 / 111_000, longitude: -121.0)
        p.speed = 20
        #expect(PoliceSpots.ahead(of: p, heading: 0, in: [s]) != nil)
        #expect(PoliceSpots.ahead(of: p, heading: 180, in: [s]) == nil)   // driving away
        p.speed = 2
        #expect(PoliceSpots.ahead(of: p, heading: 0, in: [s]) == nil)     // car park
        var far = GeoPoint(latitude: 44.0 - 3000 / 111_000, longitude: -121.0)
        far.speed = 20
        #expect(PoliceSpots.ahead(of: far, heading: 0, in: [s]) == nil)   // too far yet
        #expect(PoliceSpots.speech(for: s) == "Police spot ahead. Police were here on 3 drives.")
    }

    @Test func homeFocusUnlocksAfterFiveConfirmedHitsOnTwoDrives() {
        let r = 16_000.0
        // Four confirmed on one drive, plus an unconfirmed hit and a "not police": not yet.
        let d1 = drive((0..<4).map { hit(spot, at: t0 + Double($0) * 60, label: .confirmed) }
                       + [hit(spot, at: t0 + 300), hit(spot, at: t0 + 400, label: .falseAlarm)], at: t0)
        var s = PoliceSpots.merge(kept: [], onDisk: [d1], now: t0)
        #expect(PoliceSpots.confirmedHits(s, near: spot, within: r) == (4, 1))
        #expect(!PoliceSpots.homeFocusReady(s, near: spot, within: r))
        // A fifth on the same drive: still one drive.
        let d1b = DriveHits(driveID: d1.driveID, start: t0, incidents: d1.incidents + [hit(spot, at: t0 + 500, label: .confirmed)],
                            encounters: [], marks: [])
        s = PoliceSpots.merge(kept: [], onDisk: [d1b], now: t0)
        #expect(!PoliceSpots.homeFocusReady(s, near: spot, within: r))
        // One on another drive: ready. Far from home it doesn't count.
        let d2 = drive([hit(spot, at: t0 + 86_400, label: .confirmed)], at: t0 + 86_400)
        s = PoliceSpots.merge(kept: [], onDisk: [d1b, d2], now: t0 + 86_400)
        #expect(PoliceSpots.homeFocusReady(s, near: spot, within: r))
        let away = GeoPoint(latitude: 45.0, longitude: -121.0)
        #expect(!PoliceSpots.homeFocusReady(s, near: away, within: r))
    }
}
