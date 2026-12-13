import Foundation
import Testing
@testable import WatcherCore

/// Builders for synthetic adverts. Everything here is made up for tests unless marked "field capture".
enum Adverts {
    static func ad(_ structures: [[UInt8]]) -> String {
        structures.map { [UInt8($0.count)] + $0 }.flatMap { $0 }.map { String(format: "%02X", $0) }.joined()
    }
    static func mfg(_ company: UInt16, _ payload: [UInt8]) -> [UInt8] { [0xFF, UInt8(company & 0xFF), UInt8(company >> 8)] + payload }
    static func name(_ s: String) -> [UInt8] { [0x09] + Array(s.utf8) }
    static let flags: [UInt8] = [0x01, 0x06]

    /// Axon Signal Vehicle: company 0x034D, payload 0x02 + 9-character serial.
    static func signalVehicle(_ serial: String = "X87123ABC") -> String { ad([flags, mfg(0x034D, [0x02] + Array(serial.utf8))]) }

    /// Field capture (ACAB signatures.md): Axon METROPOLISDEVICE advert.
    static let metropolisFieldCapture = "0201061221454349564544534" + "94C4F504F5254454D010512A0002003"

    /// Axon body cam: service data (0x21) with 128-bit UUID 41584a41-4e55-5342-5743-444556494345, little-endian.
    static var bodyCam: String {
        let uuidBE: [UInt8] = [0x41, 0x58, 0x4A, 0x41, 0x4E, 0x55, 0x53, 0x42, 0x57, 0x43, 0x44, 0x45, 0x56, 0x49, 0x43, 0x45]
        return ad([flags, [0x21] + uuidBE.reversed() + [0x01]])
    }

    static func ble(_ hex: String, address: String = "C1:22:33:44:55:66", type: Int = 1, rssi: Int = -60, at t: Double = 0) -> Sighting {
        Sighting.from(BLEReport(address: address, addressType: type, rssi: rssi, connectable: true, dataHex: hex),
                      at: Date(timeIntervalSince1970: t))
    }

    static func wifi(_ ssid: String, _ bssid: String, ch: Int = 36, rssi: Int = -70, at t: Double = 0) -> Sighting {
        Sighting.from(WiFiBeacon(ssid: ssid, bssid: bssid, channel: ch, rssi: rssi), at: Date(timeIntervalSince1970: t))
    }
}

@Suite struct MatcherTests {
    let m = SignatureMatcher()

    func ids(_ s: Sighting) -> [String] { m.match(s).map(\.id) }

    @Test func catalogHasNoProblems() {
        #expect(m.catalog.problems().isEmpty, "\(m.catalog.problems())")
    }

    @Test func unknownRuleKeyIsRefused() {
        let json = #"{"version":1,"signatures":[{"id":"x","name":"x","category":"axon","tier":1,"alertAlone":false,"why":"x","match":{"on":"ble","mfgAscii":"X"}}]}"#
        #expect((try? JSONDecoder().decode(SignatureCatalog.self, from: Data(json.utf8))) == nil)
    }

    @Test func bodyCamByExactUUIDToo() {
        #expect(ids(Adverts.ble(Adverts.bodyCam)).contains("axon-bwc-uuid"))
    }

    @Test func taserSerialsNeedSerials() {
        let bwc = Adverts.ad([Adverts.flags, [0x16, 0x6B, 0xFE] + Array("D01A1234".utf8)])
        #expect(ids(Adverts.ble(bwc)).contains("axon-fe6b-serial"))
        let bare = Adverts.ad([Adverts.flags, [0x16, 0x6B, 0xFE]])
        #expect(ids(Adverts.ble(bare)) == ["axon-fe6b-bare"])
    }

    @Test func ravenNeedsTwoServices() {
        #expect(!ids(Adverts.ble(Adverts.ad([Adverts.flags, [0x03, 0x00, 0x31]]))).contains("raven-sensor"))
        #expect(ids(Adverts.ble(Adverts.ad([Adverts.flags, [0x03, 0x00, 0x31, 0x00, 0x32]]))).contains("raven-sensor"))
    }

    @Test func catalogLoadsAndRegexesCompile() {
        #expect(m.catalog.signatures.count >= 30)
        for s in m.catalog.signatures {
            for p in [s.match.ssidRegex, s.match.nameRegex, s.match.mfgASCII, s.exclude?.nameRegex, s.exclude?.mfgASCII].compactMap({ $0 }) {
                #expect((try? NSRegularExpression(pattern: p)) != nil, "bad regex in \(s.id): \(p)")
            }
            for p in (s.match.macPrefix ?? []) {
                #expect((6...9).contains(p.count) && p.allSatisfy(\.isHexDigit), "bad prefix in \(s.id): \(p)")
            }
        }
        #expect(Set(m.catalog.signatures.map(\.id)).count == m.catalog.signatures.count, "duplicate ids")
    }

    @Test func signalVehicleMatches() {
        let found = ids(Adverts.ble(Adverts.signalVehicle()))
        #expect(found.first == "axon-signal-vehicle")
        #expect(found.contains("axon-serial-mfg"))
        #expect(found.contains("axon-company-id"))
        // Extra bytes after the serial still match.
        #expect(ids(Adverts.ble(Adverts.ad([Adverts.flags, Adverts.mfg(0x034D, [0x02] + Array("X87123ABC".utf8) + [0x00, 0x01])]))).contains("axon-signal-vehicle"))
    }

    @Test func spoofSerialAndSmartwatchesAreExcluded() {
        #expect(!ids(Adverts.ble(Adverts.signalVehicle("X87002FP4"))).contains("axon-signal-vehicle"))
        let watch = Adverts.ad([Adverts.flags, Adverts.name("ID115"), Adverts.mfg(0x034D, [0x02] + Array("X87123ABC".utf8))])
        #expect(ids(Adverts.ble(watch)).isEmpty)
    }

    @Test func bodyCamTagMatchesEitherByteOrder() {
        #expect(ids(Adverts.ble(Adverts.bodyCam)).contains("axon-bwc-tag"))
    }

    @Test func metropolisFieldCaptureMatches() {
        #expect(ids(Adverts.ble(Adverts.metropolisFieldCapture)).contains("axon-metropolis-tag"))
    }

    @Test func axonPrefixNeedsAPublicAddress() {
        let plain = Adverts.ad([Adverts.flags])
        #expect(ids(Adverts.ble(plain, address: "00:25:DF:11:22:33", type: 0)).contains("axon-oui"))
        #expect(!ids(Adverts.ble(plain, address: "00:25:DF:11:22:33", type: 1)).contains("axon-oui"))
    }

    @Test func fleetHubOnlyOn5GHz() {
        #expect(ids(Adverts.wifi("8554-5g", "00:25:DF:AA:BB:CC", ch: 149)).contains("axon-fleet-hub-5ghz"))
        #expect(!ids(Adverts.wifi("x", "00:25:DF:AA:BB:CC", ch: 6)).contains("axon-fleet-hub-5ghz"))
        #expect(ids(Adverts.wifi("8554-5g", "00:25:DF:AA:BB:CC", ch: 149)).contains("fleet-5g-ssid"))
        #expect(!ids(Adverts.wifi("1204-5g", "11:22:33:44:55:66", ch: 6)).contains("fleet-5g-ssid"))
    }

    @Test func routersAreContextOnly() {
        let s = Adverts.wifi("IBR900-a1b", "00:30:44:12:34:56", ch: 44)
        let found = m.match(s)
        #expect(Set(found.map(\.id)) == ["cradlepoint", "cradlepoint-ssid"])
        #expect(found.allSatisfy { !$0.alertAlone })
    }

    @Test func flockPatterns() {
        #expect(ids(Adverts.wifi("Flock-A1B2C3", "B4:1E:52:A1:B2:C3", ch: 6)).contains("flock-ssid"))
        #expect(!ids(Adverts.wifi("Flock-Guest", "11:22:33:44:55:66", ch: 6)).contains("flock-ssid"))
        #expect(ids(Adverts.ble(Adverts.ad([Adverts.flags, Adverts.name("Penguin-1234567890")]))).contains("flock-ble-name"))
    }

    @Test func locallyAdministeredBSSIDNeverMatchesAPrefix() {
        // 02:25:DF… is the Axon prefix with the "locally administered" bit set: not Axon.
        #expect(ids(Adverts.wifi("x", "02:25:DF:AA:BB:CC", ch: 149)).isEmpty)
    }

    @Test func homeCapturesMatchNothingThatAlerts() throws {
        for file in ["ble-scan-raw", "ble-wifi-both-raw"] {
            let url = Bundle.module.url(forResource: "Fixtures/\(file)", withExtension: "tsv")!
            for row in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                let line = row.split(separator: "\t", maxSplits: 1).last.map(String.init) ?? ""
                let s: Sighting
                switch DongleCodec.decode(line) {
                case .ble(let r): s = Sighting.from(r, at: Date())
                case .wifi(let w): s = Sighting.from(w, at: Date())
                default: continue
                }
                let hits = m.match(s).filter(\.alertAlone)
                #expect(hits.isEmpty, "home capture matched \(hits.map(\.id)) on \(s.address) \(s.label)")
            }
        }
    }
}
