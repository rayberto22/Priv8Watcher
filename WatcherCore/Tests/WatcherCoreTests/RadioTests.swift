import Foundation
import Testing
@testable import WatcherCore

@Suite struct ProtocolTests {
    @Test func lineBufferJoinsChunks() {
        var b = LineBuffer()
        #expect(b.append(Data(#"{"r":"hel"#.utf8)).isEmpty)
        #expect(b.append(Data("lo\"}\r\n{\"r\"".utf8)) == [#"{"r":"hello"}"#])
    }

    @Test func decodesRealBLELine() {
        let m = DongleCodec.decode(#"{"r":"ble.adv","a":"40:79:12:0F:00:03","at":0,"rssi":-95,"c":1,"d":"02010613FFF0F09D1CC0E04B4E9803494A6C70FF6A27FE"}"#)
        guard case .ble(let r) = m else { Issue.record("not ble"); return }
        #expect(r.address == "40:79:12:0F:00:03")
        #expect(r.addressType == 0)
        #expect(r.rssi == -95)
        #expect(r.connectable)
    }

    @Test func decodesRealWiFiLine() {
        let m = DongleCodec.decode(#"{"r":"wifi.net","s":"TP-LINK_0000","b":"98:DE:D0:0F:00:14","ch":1,"rssi":-87,"sec":"wpa/wpa2","bw":20,"phy":"n","sc":0,"wps":1}"#)
        #expect(m == .wifi(WiFiBeacon(ssid: "TP-LINK_0000", bssid: "98:DE:D0:0F:00:14", channel: 1, rssi: -87, security: "wpa/wpa2")))
    }

    @Test func decodesHeat() {
        #expect(DongleCodec.decode(#"{"r":"heat","h":2,"tc":871}"#) == .heat(2))
    }

    @Test func unknownLinesAreIgnored() {
        if case .other = DongleCodec.decode("v0.19.0  boot: usb reset") {} else { Issue.record("expected other") }
        if case .other = DongleCodec.decode(#"{"r":"log.net"}"#) {} else { Issue.record("expected other") }
    }

    @Test func commandsAreReadOnly() {
        #expect(DongleCommand.wifiScanQuick(channels: [1, 6, 11, 36, 44, 149, 157, 161, 165]).line
                == #"{"c":"wifi.scan","chs":"1,6,11,36,44,149,157,161","ls":"quick"}"#)
        #expect(DongleCommand.bleScan(on: true).line == #"{"c":"ble.scan","on":1}"#)
    }
}

@Suite struct RadioTests {
    @Test func macPrefixRules() {
        let axon = MACAddress("00:25:DF:12:34:56")!
        #expect(axon.oui == "00:25:DF")
        #expect(axon.hasVendorPrefix())
        #expect(!axon.hasVendorPrefix(bleAddressType: 1))
        let local = MACAddress("D2:21:F9:0C:2E:BB")!
        #expect(local.isLocallyAdministered)
        #expect(!local.hasVendorPrefix())
        #expect(MACAddress("nope") == nil)
    }

    @Test func parsesAppleManufacturerData() {
        let ad = BLEAdvertisement.parse(hex: "02011A0CFF4C001007321FE8FE2EBB38020A00")
        #expect(ad.companyIDs == [0x004C])
        #expect(ad.txPower == 0)
    }

    @Test func parsesNameAndServices() {
        // flags, complete name "Penguin-1234567890", 16-bit service 0x3100, 128-bit service
        var bytes: [UInt8] = [0x02, 0x01, 0x06]
        let name = Array("Penguin-1234567890".utf8)
        bytes += [UInt8(name.count + 1), 0x09] + name
        bytes += [0x03, 0x03, 0x00, 0x31]
        let u128: [UInt8] = [0x6F, 0x2E, 0x17, 0xDF, 0x14, 0x18, 0xE5, 0x9F, 0xA8, 0x46, 0x32, 0x95, 0x38, 0xBB, 0xCC, 0xE8]
        bytes += [0x11, 0x07] + u128
        bytes += [0x05, 0xFF, 0x4D, 0x03, 0x01, 0x02]   // company 0x034D (Axon/TASER)
        let ad = BLEAdvertisement.parse(bytes: bytes)
        #expect(ad.name == "Penguin-1234567890")
        #expect(ad.serviceUUIDs == ["3100", "E8CCBB38-9532-46A8-9FE5-1814DF172E6F"])
        #expect(ad.companyIDs == [0x034D])
        #expect(ad.manufacturerData[0x034D] == "0102")
    }

    @Test func truncatedDataDoesNotCrash() {
        _ = BLEAdvertisement.parse(hex: "0BFF4C")
        _ = BLEAdvertisement.parse(hex: "")
        _ = BLEAdvertisement.parse(hex: "0203FF")
    }

    @Test func vendorLookup() {
        let dir = VendorDirectory.shared
        #expect(dir.count > 30_000)
        #expect(dir.vendor(for: MACAddress("00:25:DF:00:00:01")!)?.uppercased().contains("TASER") == true
                || dir.vendor(for: MACAddress("00:25:DF:00:00:01")!)?.uppercased().contains("AXON") == true)
        #expect(dir.vendor(for: MACAddress("D2:21:F9:0C:2E:BB")!) == nil)
    }

    @Test func everyFixtureLineParses() throws {
        let url = Bundle.module.url(forResource: "Fixtures/ble-scan-raw", withExtension: "tsv")!
        let text = try String(contentsOf: url, encoding: .utf8)
        var ble = 0
        for row in text.split(separator: "\n") {
            let line = row.split(separator: "\t", maxSplits: 1).last.map(String.init) ?? ""
            if case .ble(let r) = DongleCodec.decode(line) {
                ble += 1
                _ = BLEAdvertisement.parse(hex: r.dataHex)
                #expect(MACAddress(r.address) != nil)
            }
        }
        #expect(ble > 800)
    }
}

/// Firmware 0.19.1 (docs/DONGLE-0.19.1-from-Priv8Scout.md).
@Suite struct Firmware0191Tests {
    static let status = #"{"r":"status","up":812,"heap":58800,"minheap":53700,"flush":0,"pace":0,"act":0,"log":0,"roam":0,"usb":0,"ble":1,"bles":4120,"bled":3,"blelow":0,"txr":0,"txd":0,"cmdd":2,"stack":900,"lost":0,"session":0,"store":"flash","tc":412,"heat":0,"bands":3,"mac":"AA:BB:CC:A9:11:9B","block":40000,"psram":0,"dr":8,"drops":2,"rr":1,"boot":57,"advf":0,"advh":1,"adv":0,"wto":0,"ci":60,"cto":6000}"#

    @Test func versionsCompareByNumber() {
        #expect(DongleProtocol.firmware("0.19.1", isAtLeast: "0.19.1"))
        #expect(DongleProtocol.firmware("0.19.10", isAtLeast: "0.19.2"))
        #expect(DongleProtocol.firmware("0.20", isAtLeast: "0.19.1"))
        #expect(DongleProtocol.firmware("1.0.0", isAtLeast: "0.19.1"))
        #expect(!DongleProtocol.firmware("0.19.0", isAtLeast: "0.19.1"))
        #expect(!DongleProtocol.firmware("0.19", isAtLeast: "0.19.1"))
        #expect(!DongleProtocol.firmware("demo", isAtLeast: "0.19.1"))
        #expect(!DongleProtocol.firmware(nil, isAtLeast: "0.19.1"))
        #expect(!DongleProtocol.firmware("?", isAtLeast: "0.19.1"))
    }

    @Test func theNewStatusFieldsAreRead() {
        guard case .status(let s) = DongleCodec.decode(Self.status), let h = s.health else { Issue.record("expected status"); return }
        #expect(s.uptime == 812 && s.bleDropped == 3 && s.commandsDropped == 2 && s.heap == 58800 && s.minHeap == 53700)
        #expect(h.dropReason == 8 && h.drops == 2 && h.resetReason == 1 && h.boot == 57)
        #expect(h.advHealed == 1 && h.advFailures == 0 && h.interval == 60 && h.timeout == 6000 && h.settled)
        #expect(s.summary.contains("time-out 6000 ms") && s.summary.contains("boot 57 by power-on"))
        #expect(!s.summary.contains("AA:BB"))   // the dongle's own address is not for logs or exports
    }

    @Test func oldFirmwareStatusHasNoHealth() {
        guard case .status(let s) = DongleCodec.decode(#"{"r":"status","up":5,"bles":1,"bled":0,"heat":0}"#) else { Issue.record("expected status"); return }
        #expect(s.health == nil)
        #expect(DongleStatus.explainDrop(before: nil, after: s) == nil)
    }

    @Test func scansCarryAnIdOnlyWhenGiven() {
        #expect(DongleCommand.wifiScanQuick(channels: [1, 6], id: 8).line == #"{"c":"wifi.scan","chs":"1,6","ls":"quick","id":8}"#)
        #expect(DongleCommand.wifiScanAll(id: 9).line == #"{"c":"wifi.scan","id":9}"#)
        #expect(DongleCommand.wifiScanAll().line == #"{"c":"wifi.scan"}"#)
        #expect(DongleCodec.decode(#"{"r":"wifi.done","n":24,"id":8}"#) == .wifiDone(count: 24, stopped: false, id: 8))
        #expect(DongleCodec.decode(#"{"r":"wifi.done","n":3,"stopped":1}"#) == .wifiDone(count: 3, stopped: true, id: nil))
        #expect(DongleCodec.decode(#"{"r":"wifi.restart","n":13,"id":7}"#) == .wifiRestart(count: 13, id: 7))
        #expect(DongleCodec.decode(#"{"r":"busy","n":2}"#) == .busy(count: 2))
        #expect(DongleCodec.decode(#"{"r":"wifi.ch","ch":36,"i":4,"of":8}"#) == .wifiProgress(index: 4, of: 8))
    }

    private func status(up: Int = 100, drops: Int = 0, dr: Int = 0, boot: Int = 5, rr: Int = 1, advh: Int = 0, advf: Int = 0,
                        cto: Int = 6000, minHeap: Int = 53_000, low: Bool = false) -> DongleStatus {
        var h = DongleLinkHealth()
        h.drops = drops; h.dropReason = dr; h.boot = boot; h.resetReason = rr; h.advHealed = advh; h.advFailures = advf
        h.timeout = cto; h.interval = 60
        return DongleStatus(uptime: up, heap: 58_000, minHeap: minHeap, lowMemory: low, health: h)
    }

    @Test func aDropIsExplainedByItsCause() {
        let before = status(up: 100, drops: 1)
        // A: it had to repair its advertising.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 400, drops: 2, dr: 8, advh: 1))?.contains("cause A") == true)
        // B: the time-out wasn't 6 s before the drop.
        #expect(DongleStatus.explainDrop(before: status(drops: 1, cto: 720), after: status(up: 130, drops: 2, dr: 8))?.contains("cause B") == true)
        // C: silent with the time-out in force and memory fine.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 130, drops: 2, dr: 8))?.contains("cause C") == true)
        // E: the same with memory low.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 130, drops: 2, dr: 8, minHeap: 21_000))?.contains("cause E") == true)
        // D: it restarted by crash; a power cut is said as such; a software restart points at the advertising repair.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 3, boot: 6, rr: 4))?.contains("cause D") == true)
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 3, boot: 6, rr: 1))?.contains("lost power") == true)
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 3, boot: 6, rr: 3))?.contains("cause A") == true)
        // The phone or the dongle hung up.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 130, drops: 2, dr: 19))?.contains("iPhone ended") == true)
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 130, drops: 2, dr: 22))?.contains("dongle ended") == true)
        // No link ended since the last status: nothing to say.
        #expect(DongleStatus.explainDrop(before: before, after: status(up: 130, drops: 1, dr: 8)) == nil)
        // Nothing recorded before the drop: said, without a cause.
        #expect(DongleStatus.explainDrop(before: nil, after: status(up: 130, drops: 1, dr: 8))?.contains("wasn't recorded") == true)
    }

    @Test func wildCountersAreClamped() {
        guard case .status(let s) = DongleCodec.decode(#"{"r":"status","up":-5,"dr":-9,"drops":99999999999,"cto":-1,"boot":3}"#) else { Issue.record("expected status"); return }
        #expect(s.uptime == 0 && s.health?.dropReason == 0 && s.health?.timeout == 0 && s.health?.drops == 1_000_000_000)
    }
}


/// Firmware 0.19.2 (docs/DONGLE-0.19.2-from-Priv8Scout.md): memory saves and pauses, and LOW means low now.
@Suite struct Firmware0192Tests {
    static func line(low: Int = 0, minheap: Int = 44_000, blet: Int = 0, blep: Int = 0) -> String {
        #"{"r":"status","up":900,"heap":47000,"minheap":\#(minheap),"bles":5000,"bled":0,"blelow":\#(low),"cmdd":0,"heat":0,"dr":0,"drops":0,"rr":1,"boot":60,"advf":0,"advh":0,"adv":0,"wto":0,"ci":60,"cto":6000,"blet":\#(blet),"blep":\#(blep)}"#
    }

    private func decode(_ l: String) -> DongleStatus? {
        guard case .status(let s) = DongleCodec.decode(l) else { return nil }
        return s
    }

    @Test func theMemoryCountersAreReadAndLogged() throws {
        let s = try #require(decode(Self.line(low: 1, blet: 337, blep: 2)))
        #expect(s.memoryEmpties == 337 && s.memoryPauses == 2 && s.lowMemory)
        #expect(s.summary.contains("LOW now") && s.summary.contains("memory saves 337") && s.summary.contains("memory pauses 2"))
    }

    @Test func olderFirmwareSaysLowSincePowerOn() throws {
        let s = try #require(decode(Firmware0191Tests.status.replacingOccurrences(of: #""blelow":0"#, with: #""blelow":1"#)))
        #expect(s.memoryEmpties == nil && s.memoryPauses == nil)
        #expect(s.summary.contains("LOW (since power-on)") && !s.summary.contains("memory saves"))
    }

    @Test func aChangeInMemoryIsWorthALogLine() throws {
        let a = try #require(decode(Self.line()))
        #expect(try #require(decode(Self.line(blet: 1))).watched != a.watched)
        #expect(try #require(decode(Self.line(blep: 1))).watched != a.watched)
        #expect(try #require(decode(Self.line(minheap: 40_000))).watched != a.watched)
        #expect(try #require(decode(Self.line(low: 1))).watched != a.watched)
        #expect(try #require(decode(Self.line())).watched == a.watched)
    }
}
