import Foundation
import Testing
@testable import WatcherCore

@Suite struct CameraTileTests {
    let inland = GeoPoint(latitude: 44.7298, longitude: -121.8166)
    let coast = GeoPoint(latitude: 45.3523, longitude: -124.0543)

    @Test func homeAreaReachesLongBeach() {
        let tiles = CameraTile.around(inland, radius: CameraIndex.radius)
        #expect(tiles.contains(CameraTile(containing: coast)))
        #expect(tiles.contains(CameraTile(containing: inland)))
        #expect(!tiles.contains(CameraTile(containing: GeoPoint(latitude: 36.74, longitude: -119.78))))   // Fresno
        #expect(tiles.count < 60)
    }

    @Test func tileNamesRoundTrip() {
        let t = CameraTile(containing: inland)
        #expect(t.description == "44_-122")
        #expect(CameraTile("44_-122") == t)
    }

    @Test func planDownloadsNearestFirstRefreshesWeeklyForgetsAfter30Days() {
        var idx = CameraIndex()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let first = idx.plan(around: inland, now: t0)
        #expect(first.download.first == CameraTile(containing: inland))
        #expect(first.forget.isEmpty)
        for t in first.download { idx.tiles[t.description] = .init(fetched: t0, lastNeeded: t0, count: 1) }

        // A day later at home: nothing to do.
        #expect(idx.plan(around: inland, now: t0 + 86_400).download.isEmpty)

        // Fly to Fresno: Fresno tiles download, home stays for now.
        let fresno = GeoPoint(latitude: 36.74, longitude: -119.78)
        let trip = idx.plan(around: fresno, now: t0 + 2 * 86_400)
        #expect(trip.download.first == CameraTile(containing: fresno))
        #expect(trip.forget.isEmpty)
        for t in trip.download { idx.tiles[t.description] = .init(fetched: t0 + 2 * 86_400, lastNeeded: t0 + 2 * 86_400, count: 1) }

        // Home after the week: home tiles are 9 days old, so they refresh; Fresno is kept.
        let back = idx.plan(around: inland, now: t0 + 9 * 86_400)
        #expect(Set(back.download) == CameraTile.around(inland, radius: CameraIndex.radius))
        #expect(back.forget.isEmpty)

        // 31 days after leaving Fresno: Fresno is forgotten, home is not.
        let later = idx.plan(around: inland, now: t0 + 34 * 86_400)
        #expect(later.forget.contains(CameraTile(containing: fresno)))
        #expect(!later.forget.contains(CameraTile(containing: inland)))
    }

    @Test func blocksAreAtMostTwoByTwo() {
        let tiles = CameraTile.around(inland, radius: CameraIndex.radius).sorted()
        let blocks = OverpassCameras.blocks(tiles)
        #expect(blocks.flatMap { $0 }.count == tiles.count)
        for b in blocks {
            #expect(Set(b.map(\.lat)).count <= 2 && Set(b.map(\.lon)).count <= 2)
        }
        #expect(OverpassCameras.query(for: [CameraTile(lat: 45, lon: -122)]).contains("[bbox:45,-122,46,-121]"))
    }
}

@Suite struct OverpassParseTests {
    @Test func readsCamerasAndSkipsTheRest() throws {
        let json = """
        {"version":0.6,"elements":[
          {"type":"node","id":1,"lat":36.8,"lon":-119.8,"tags":{"man_made":"surveillance","surveillance:type":"ALPR","manufacturer":"Flock Safety","direction":"90"}},
          {"type":"node","id":2,"lat":36.81,"lon":-119.8,"tags":{"highway":"speed_camera"}},
          {"type":"node","id":3,"lat":36.82,"lon":-119.8,"tags":{"highway":"speed_camera","note":"Red light camera"}},
          {"type":"node","id":4,"lat":36.83,"lon":-119.8,"tags":{"highway":"red_light_camera","direction":"N;S"}},
          {"type":"node","id":5,"lat":36.84,"lon":-119.8,"tags":{"amenity":"cafe"}},
          {"type":"node","id":6,"lat":36.85,"lon":-119.8}
        ]}
        """
        let cams = try OverpassCameras.parse(Data(json.utf8))
        #expect(cams.map(\.id) == [1, 2, 3, 4])
        #expect(cams[0].kind == .plateReader && cams[0].isFlock && cams[0].directions == [90])
        #expect(cams[1].kind == .speed)
        #expect(cams[2].kind == .redLight)
        #expect(cams[3].directions == [0, 180])
    }

    @Test func errorPagesAreNotData() {
        let html = "<?xml version=\"1.0\"?><html><body>runtime error: open64</body></html>"
        #expect(throws: OverpassCameras.Failure.self) { try OverpassCameras.parse(Data(html.utf8)) }
        let timedOut = #"{"elements":[],"remark":"runtime error: Query timed out"}"#
        #expect(throws: OverpassCameras.Failure.self) { try OverpassCameras.parse(Data(timedOut.utf8)) }
    }

    @Test func directionFormats() {
        #expect(OverpassCameras.directions("270") == [270])
        #expect(OverpassCameras.directions("NE") == [45])
        #expect(OverpassCameras.directions("90;270") == [90, 270])
        #expect(OverpassCameras.directions("350-10") == [0])
        #expect(OverpassCameras.directions("forward").isEmpty)
    }
}

@Suite struct CameraAheadTests {
    // Driving north along a road at lon -119.8.
    let here = GeoPoint(latitude: 36.8000, longitude: -119.8000, speed: 15, course: 0)
    func cam(_ id: Int64, dLat: Double, dLon: Double = 0, dirs: [Double] = [], kind: CameraKind = .plateReader) -> KnownCamera {
        KnownCamera(id: id, lat: 36.8 + dLat, lon: -119.8 + dLon, kind: kind, maker: "Flock Safety", directions: dirs)
    }

    @Test func warnsForCameraAheadOnly() {
        let map = CameraMap([
            cam(1, dLat: 0.003),               // ~330 m ahead
            cam(2, dLat: -0.003),              // behind
            cam(3, dLat: 0.0, dLon: 0.004),    // off to the side
            cam(4, dLat: 0.006),               // ~670 m: too far yet
        ])
        let hits = CameraAhead.ahead(of: here, heading: 0, in: map)
        #expect(hits.map(\.camera.id) == [1])
    }

    @Test func fasterMeansWarnedFurtherAhead() {
        #expect(CameraAhead.warnDistance(atSpeed: nil) == 400)
        #expect(CameraAhead.warnDistance(atSpeed: 15) == 400)          // 34 mph: 20 s would be 300 m, so 400
        #expect(CameraAhead.warnDistance(atSpeed: 31.3) == 626)        // 70 mph
        #expect(CameraAhead.warnDistance(atSpeed: 60) == 750)          // never past what the map lookup covers
        let map = CameraMap([cam(4, dLat: 0.0055)])                    // ~610 m ahead
        #expect(CameraAhead.ahead(of: here, heading: 0, in: map).isEmpty)                         // 34 mph: not yet
        let fast = GeoPoint(latitude: here.latitude, longitude: here.longitude, speed: 31.3, course: 0)
        #expect(CameraAhead.ahead(of: fast, heading: 0, in: map).map(\.camera.id) == [4])         // 70 mph: now
    }

    @Test func skipsCameraWatchingTheCrossStreet() {
        let map = CameraMap([cam(1, dLat: 0.003, dirs: [90]), cam(2, dLat: 0.0031, dirs: [180]), cam(3, dLat: 0.0032, dirs: [10])])
        #expect(CameraAhead.ahead(of: here, heading: 0, in: map).map(\.camera.id) == [2, 3])
    }

    /// Highway 99, 2026-12-07: at 70 mph the 40° cone reached 400 m to the side, onto side streets.
    @Test func skipsCameraFarToTheSideOfAFreeway() {
        let fast = GeoPoint(latitude: here.latitude, longitude: here.longitude, speed: 31.3, course: 0)
        // Both ~600 m ahead: one 300 m to the side (inside the cone, on a side street), one 60 m (on the road).
        let map = CameraMap([cam(1, dLat: 0.0054, dLon: 0.0034), cam(2, dLat: 0.0054, dLon: 0.00067)])
        #expect(CameraAhead.ahead(of: fast, heading: 0, in: map).map(\.camera.id) == [2])
        let side = CameraAhead.sideways(of: map.camera(id: 1)!.point, from: fast, heading: 0)
        #expect(side > 290 && side < 310)
    }

    @Test func kindsCanBeTurnedOff() {
        let map = CameraMap([cam(1, dLat: 0.003), cam(2, dLat: 0.002, kind: .redLight)])
        #expect(CameraAhead.ahead(of: here, heading: 0, in: map, kinds: [.redLight]).map(\.camera.id) == [2])
    }

    @Test func speech() {
        #expect(CameraAhead.speech(for: [cam(1, dLat: 0)]) == "Flock camera ahead")
        #expect(CameraAhead.speech(for: [cam(1, dLat: 0), cam(2, dLat: 0)]) == "2 Flock cameras ahead")
        #expect(CameraAhead.speech(for: [cam(1, dLat: 0, kind: .redLight)]) == "Red-light camera ahead")
    }

    @Test func oldGeoPointsStillDecode() throws {
        let old = #"{"latitude":1,"longitude":2,"speed":3}"#
        let p = try JSONDecoder().decode(GeoPoint.self, from: Data(old.utf8))
        #expect(p.course == nil && p.speed == 3)
    }
}

@Suite struct CameraServerTests {
    @Test func noRussianServers() {
        #expect(!OverpassCameras.servers.contains { ($0.host ?? "").hasSuffix(".ru") })
        #expect(OverpassCameras.servers.first?.host == "overpass-api.de")
    }
}

@Suite struct CameraMuteTests {
    let here = GeoPoint(latitude: 36.8000, longitude: -119.8000, speed: 15, course: 0)
    func cam(_ id: Int64, dLat: Double = 0.003) -> KnownCamera {
        KnownCamera(id: id, lat: 36.8 + dLat, lon: -119.8, kind: .plateReader, maker: "Flock Safety")
    }

    @Test func mutedCamerasAreNotWarned() {
        let map = CameraMap([cam(1), cam(2, dLat: 0.0031)])
        #expect(CameraAhead.ahead(of: here, heading: 0, in: map, muted: [1]).map(\.camera.id) == [2])
    }

    @Test func muteTheLastWarningThenUndo() {
        var m = CameraMutes()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        m.warned([cam(1)], at: t)
        m.warned([cam(2), cam(3)], at: t + 60)
        #expect(m.lastWarning(now: t + 120).map(\.id) == [2, 3])
        #expect(m.lastWarning(now: t + 60 + CameraMutes.lastWarningWindow + 1).isEmpty)   // too long ago

        #expect(m.mute(m.lastWarning(now: t + 120), at: t + 120).count == 2)
        #expect(m.ids == [2, 3])
        #expect(m.mute([cam(2)], at: t + 130).isEmpty)   // already muted
        m.mute([cam(1)], at: t + 200)
        #expect(m.unmuteLast().map(\.id) == [1])         // undo takes back only the latest mute
        #expect(m.ids == [2, 3])
        m.unmute([2])
        #expect(m.ids == [3])
    }

    @Test func recentKeepsOneEntryPerCameraAndAtMost20() {
        var m = CameraMutes()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<30 { m.warned([cam(Int64(i % 25))], at: t + Double(i)) }
        #expect(m.recent.count == CameraMutes.recentLimit)
        #expect(Set(m.recent.map(\.id)).count == m.recent.count)
        #expect(m.recent.first?.id == 4)   // i = 29 -> camera 4, newest first
    }

    @Test func roundTripsAsJSON() throws {
        var m = CameraMutes()
        m.warned([cam(1)], at: Date(timeIntervalSince1970: 1_800_000_000))
        m.mute([cam(1)], at: Date(timeIntervalSince1970: 1_800_000_100))
        let back = try JSONDecoder().decode(CameraMutes.self, from: JSONEncoder().encode(m))
        #expect(back == m)
    }
}

@Suite struct OrphanDriveTests {
    @Test func foldersWithoutDriveJSONAreRemovedOnlyWhenOld() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("orphan-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DriveStore(root: root)
        let kept = DriveRecord(start: Date())
        try store.saveRecordNow(kept)
        let orphan = root.appendingPathComponent("Drives/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: orphan, withIntermediateDirectories: true)
        try Data("# header\n".utf8).write(to: orphan.appendingPathComponent("raw.tsv"))

        #expect(await store.removeOrphans(olderThan: 600) == 0)                              // just made: left alone
        #expect(await store.removeOrphans(olderThan: 600, now: Date() + 3600) == 1)
        #expect(!FileManager.default.fileExists(atPath: orphan.path))
        #expect(await store.drives().map(\.id) == [kept.id])
    }
}

@Suite struct CameraWarningSavedTests {
    static let flock = KnownCamera(id: 11, lat: 45.5708, lon: -122.5446, kind: .plateReader, maker: "Flock Safety")
    static let raw = """
    # Watcher raw capture. Drive started 2026-12-06T19:04:01Z.
         1.00\tGPS\t{"lat":45.700000,"lon":-121.900000,"v":27.0,"acc":5}
         2.00\tBLE\tsomething
        10.50\tCAMERA\twarned\tplateReader\t11\t479 m
        11.00\tGPS\t{"lat":45.710000,"lon":-121.910000,"v":27.0,"acc":5}
        12.00\tCAMERA\tpassed\tplateReader\t11\tFlock Safety\t60 m
        40.00\tCAMERA\twarned\tplateReader\t22,33\t384 m
        41.00\tCAMERA\twarned\tbogus
    """

    @Test func recoversWarningsFromTheRawRecording() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let w = CameraWarning.recover(fromRaw: Self.raw, driveStart: start) { $0 == 11 ? Self.flock : nil }
        #expect(w.count == 2)
        #expect(w[0].time == start.addingTimeInterval(10))   // whole seconds, as drive files keep times
        #expect(w[0].speech == "Flock camera ahead")
        #expect(w[0].cameras == [Self.flock])
        #expect(w[0].distance == 479)
        #expect(w[0].location?.latitude == 45.7)
        // Cameras no longer on the phone: placed where you were, kind kept.
        #expect(w[1].speech == "2 plate cameras ahead")
        #expect(w[1].cameras.map(\.id) == [22, 33])
        #expect(w[1].cameras[0].lat == 45.71 && w[1].location?.longitude == -121.91)
    }

    @Test func cameraMapFindsByID() {
        let m = CameraMap([Self.flock])
        #expect(m.camera(id: 11) == Self.flock)
        #expect(m.camera(id: 12) == nil)
    }

    @Test func savedWithTheDriveAndRecoveredOnceForOldDrives() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watcher-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DriveStore(root: root)
        let flock = Self.flock

        // New drives: saved and loaded with the drive; the export rounds where you were, not the camera.
        var rec = DriveRecord(start: Date(timeIntervalSince1970: 2_000_000))
        rec.active = false
        let warning = CameraWarning(time: rec.start, location: GeoPoint(latitude: 45.123456, longitude: -122.654321),
                                    speech: "Flock camera ahead", cameras: [flock], distance: 400)
        try await store.save(DriveSnapshot(record: rec, encounters: [], incidents: [], devices: DeviceLog(), track: [],
                                           cameraWarnings: [warning]))
        #expect(try await store.load(rec.id).cameraWarnings == [warning])
        let red = try await store.load(rec.id).redactedForExport().cameraWarnings[0]
        #expect(red.location?.latitude == 45.12 && red.cameras == [flock])
        // It has cameras.json: nothing to recover.
        #expect(await store.recoverCameraWarnings(rec.id) { _ in flock }.isEmpty)

        // An old drive: no cameras.json, a raw recording. Rebuilt once, saved, counted.
        var old = DriveRecord(start: Date(timeIntervalSince1970: 3_000_000))
        old.active = false
        try await store.saveRecord(old)
        try Self.raw.write(to: store.rawURL(old.id), atomically: true, encoding: .utf8)
        #expect(try await store.load(old.id).cameraWarnings.isEmpty)
        let got = await store.recoverCameraWarnings(old.id) { $0 == 11 ? flock : nil }
        #expect(got.count == 2)
        #expect(try await store.load(old.id).cameraWarnings == got)
        #expect(await store.drives().first { $0.id == old.id }?.cameraWarningCount == 2)
        #expect(await store.recoverCameraWarnings(old.id) { _ in flock }.isEmpty)   // once only

        // A running drive is never touched.
        let running = DriveRecord(start: Date(timeIntervalSince1970: 4_000_000))
        try await store.saveRecord(running)
        try Self.raw.write(to: store.rawURL(running.id), atomically: true, encoding: .utf8)
        #expect(await store.recoverCameraWarnings(running.id) { _ in flock }.isEmpty)
    }
}
