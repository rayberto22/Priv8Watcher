import Foundation

/// Service and characteristic UUIDs of the Priv8 dongle (firmware 0.19 and 0.19.1, protocol v1).
/// Spec: Priv8Scout/PROBE.md. Watcher never changes the firmware (it is changed only from the Priv8Scout project).
public enum DongleProtocol {
    /// First firmware with scan ids, `wifi.restart`, `busy`, link health in `status`, and a `status` that answers
    /// during a sweep (docs/DONGLE-0.19.1-from-Priv8Scout.md).
    public static let linkHealthFirmware = "0.19.1"

    /// True if firmware version `fw` ("0.19.1") is `wanted` or newer. An unreadable version is taken as older.
    public static func firmware(_ fw: String?, isAtLeast wanted: String) -> Bool {
        func parts(_ v: String) -> [Int]? {
            let p = v.split(separator: ".").map { Int($0) }
            return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 }
        }
        guard let fw, let a = parts(fw), let b = parts(wanted) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    public static let serviceUUID = "7C1D0001-8B7E-4C6A-9F3A-5E2D1B0A4F10"
    public static let commandUUID = "7C1D0002-8B7E-4C6A-9F3A-5E2D1B0A4F10"
    public static let responseUUID = "7C1D0003-8B7E-4C6A-9F3A-5E2D1B0A4F10"
    /// WiFi channels to check in a fast scan: where in-car routers and dash-cam hotspots usually sit.
    public static let quickChannels = [1, 6, 11, 36, 44, 149, 157, 161]
}

/// One access point from a WiFi scan (`wifi.net`).
public struct WiFiBeacon: Sendable, Equatable, Codable {
    public var ssid: String
    public var bssid: String
    public var channel: Int
    public var rssi: Int
    public var security: String?

    public init(ssid: String, bssid: String, channel: Int, rssi: Int, security: String? = nil) {
        self.ssid = ssid; self.bssid = bssid; self.channel = channel; self.rssi = rssi; self.security = security
    }
}

/// One Bluetooth LE broadcast heard by the dongle (`ble.adv`).
public struct BLEReport: Sendable, Equatable, Codable {
    public var address: String
    /// 0 public, 1 random (as the ESP32 reports it).
    public var addressType: Int
    public var rssi: Int
    public var connectable: Bool
    /// Raw advertising data plus scan response, as hex.
    public var dataHex: String

    public init(address: String, addressType: Int, rssi: Int, connectable: Bool, dataHex: String) {
        self.address = address; self.addressType = addressType; self.rssi = rssi
        self.connectable = connectable; self.dataHex = dataHex
    }
}

public struct DongleHello: Sendable, Equatable {
    public var firmware: String
    public var name: String
    public var capabilities: [String]
}

/// What firmware 0.19.1 and later says in `status` about its Bluetooth link and its own restarts. Every counter but
/// `boot` is lost when the dongle loses power, so Watcher reads it right after each connect.
public struct DongleLinkHealth: Sendable, Equatable {
    /// Why the last link ended (Bluetooth error code): 0 none yet, 8 it went silent (supervision time-out),
    /// 19 the phone hung up, 22 the dongle hung up, 62 the connection never got going.
    public var dropReason = 0
    /// Links ended since power-on.
    public var drops = 0
    /// Why the chip last started: 1 power-on, 3 software restart, 4 crash, 5/6/7 watchdog, 9 brownout, 11 USB, 14 power glitch.
    public var resetReason = 0
    /// Starts ever (survives power-off).
    public var boot = 0
    /// Times advertising was refused.
    public var advFailures = 0
    /// Times it found itself off the air and started advertising again.
    public var advHealed = 0
    /// WiFi channel scans stopped after running 4 s.
    public var scanTimeouts = 0
    /// The link's interval and time-out as the phone granted them, in ms (0: no link). 6000 is the safe time-out.
    public var interval = 0
    public var timeout = 0

    public init() {}

    /// The 6-second time-out the dongle asks for is in force.
    public var settled: Bool { timeout >= 6000 }

    public var dropReasonText: String {
        switch dropReason {
        case 0: return "none yet"
        case 8: return "went silent (8)"
        case 19: return "the iPhone hung up (19)"
        case 22: return "the dongle hung up (22)"
        case 62: return "never got going (62)"
        default: return "code \(dropReason)"
        }
    }

    public var resetReasonText: String {
        switch resetReason {
        case 1: return "power-on"
        case 3: return "software restart"
        case 4: return "crash"
        case 5, 6, 7: return "watchdog"
        case 9: return "brownout (power dipped)"
        case 11: return "USB"
        case 14: return "power glitch"
        default: return "reason \(resetReason)"
        }
    }
}

public struct DongleStatus: Sendable, Equatable {
    public var uptime: Int
    public var bleHeard: Int
    public var bleDropped: Int
    /// 0 ok, 1 warm, 2 hot (paused), 3 cold (paused).
    public var heat: Int
    /// Free memory now and the lowest since it started, in bytes (nil: not reported).
    public var heap: Int?
    public var minHeap: Int?
    /// Bluetooth listening was paused for low memory. Firmware 0.19.2+: low *now* (cleared when listening starts again
    /// with room). Before 0.19.2: low at some point since power-on.
    public var lowMemory = false
    /// Firmware 0.19.2+ (nil before): times the dongle emptied its Bluetooth library's copy to save memory and kept
    /// listening (`blet`). Climbing in a crowd is normal.
    public var memoryEmpties: Int?
    /// Firmware 0.19.2+ (nil before): times listening stopped at the memory floor (`blep`). Should stay near 0.
    public var memoryPauses: Int?
    /// Commands turned away because its queue was full, since power-on.
    public var commandsDropped = 0
    /// nil on firmware before 0.19.1.
    public var health: DongleLinkHealth?

    public init(uptime: Int, bleHeard: Int = 0, bleDropped: Int = 0, heat: Int = 0, heap: Int? = nil, minHeap: Int? = nil,
                lowMemory: Bool = false, memoryEmpties: Int? = nil, memoryPauses: Int? = nil, commandsDropped: Int = 0,
                health: DongleLinkHealth? = nil) {
        self.uptime = uptime; self.bleHeard = bleHeard; self.bleDropped = bleDropped; self.heat = heat
        self.heap = heap; self.minHeap = minHeap; self.lowMemory = lowMemory
        self.memoryEmpties = memoryEmpties; self.memoryPauses = memoryPauses
        self.commandsDropped = commandsDropped; self.health = health
    }

    /// One line for the debug log.
    public var summary: String {
        var s = "up \(uptime) s, heat \(heat), dropped \(bleDropped)"
        if let heap, let minHeap {
            let low = lowMemory ? (memoryPauses == nil ? " LOW (since power-on)" : " LOW now") : ""
            s += ", memory \(heap / 1000) KB (lowest \(minHeap / 1000) KB)\(low)"
        }
        if let memoryEmpties, let memoryPauses {
            s += ", memory saves \(memoryEmpties) (kept listening), memory pauses \(memoryPauses)"
        }
        if commandsDropped > 0 { s += ", commands turned away \(commandsDropped)" }
        guard let h = health else { return s + " (firmware before 0.19.1: no link health)" }
        s += ", boot \(h.boot) by \(h.resetReasonText), links ended \(h.drops), last: \(h.dropReasonText)"
        s += ", off-air repairs \(h.advHealed), advertising refused \(h.advFailures), scan time-outs \(h.scanTimeouts)"
        s += ", link \(h.interval) ms / time-out \(h.timeout) ms"
        return s
    }

    /// The counters whose change is worth a log line during a drive.
    public var watched: [Int] {
        // The lowest-memory mark only steps down, so its change shows *when* memory got low (0.19.2 notes).
        let memory = [lowMemory ? 1 : 0, minHeap ?? -1, memoryEmpties ?? -1, memoryPauses ?? -1]
        guard let h = health else { return [bleDropped, commandsDropped] + memory }
        return [bleDropped, commandsDropped, h.drops, h.boot, h.advFailures, h.advHealed,
                h.scanTimeouts, h.interval, h.timeout] + memory
    }

    /// What the first status after a reconnect says about why the link went away, against the last status from
    /// before (`before`, if any). The letters are the causes in docs/DONGLE-NOTES-for-Priv8Scout.md. Nil: nothing
    /// to say (old firmware, or no link has ended).
    public static func explainDrop(before: DongleStatus?, after: DongleStatus) -> String? {
        guard let h = after.health else { return nil }
        let was = before?.health
        // D: it started again in between. Its counters began from zero, so nothing else can be compared.
        let restarted = was.map { h.boot > $0.boot } ?? false || (before.map { after.uptime < $0.uptime } ?? false)
        if restarted {
            switch h.resetReason {
            case 1: return "the dongle lost power and started again (the car switched it off?)"
            case 3: return "the dongle restarted itself (its advertising repair gave up, or a planned restart): cause A"
            default: return "the dongle restarted: \(h.resetReasonText): cause D"
            }
        }
        guard h.drops > (was?.drops ?? 0) else { return nil }
        var parts: [String] = []
        let healed = h.advHealed - (was?.advHealed ?? 0), refused = h.advFailures - (was?.advFailures ?? 0)
        if healed > 0 || refused > 0 {
            parts.append("it was off the air and repaired itself (\(healed) repair(s), \(refused) refusal(s)): cause A")
        }
        switch h.dropReason {
        case 8:
            if let t = was?.timeout, t > 0, t < 6000 {
                parts.append("the link went silent while its time-out was only \(t) ms: cause B")
            } else if was == nil {
                parts.append("the link went silent (its time-out before the drop wasn't recorded)")
            } else if after.lowMemory || (after.minHeap ?? .max) < 30_000 {
                parts.append("the link went silent with the 6 s time-out in force and memory low: cause E")
            } else {
                parts.append("the link went silent with the 6 s time-out in force: radio starved, cause C")
            }
        case 19: parts.append("the iPhone ended the link")
        case 22: parts.append("the dongle ended the link (another app's \"away\", or an unpaired device sent away)")
        case 62: parts.append("the connection never got going")
        default: parts.append("the link ended with code \(h.dropReason)")
        }
        return parts.joined(separator: "; ")
    }
}

public enum DongleMessage: Sendable, Equatable {
    case hello(DongleHello)
    case wifi(WiFiBeacon)
    /// A sweep ended. `id`: the one Watcher sent with that `wifi.scan` (firmware 0.19.1+), nil otherwise.
    case wifiDone(count: Int, stopped: Bool, id: Int?)
    /// A sweep moved to its next channel (`wifi.ch`): the sign that it is running.
    case wifiProgress(index: Int, of: Int)
    /// A sweep was replaced by a newer `wifi.scan` before it finished (firmware 0.19.1+); the newer one is running.
    case wifiRestart(count: Int, id: Int?)
    /// The dongle's command queue was full and it turned a command away (firmware 0.19.1+); `count` since power-on.
    case busy(count: Int)
    case ble(BLEReport)
    case bleStopped(reason: String)
    case status(DongleStatus)
    /// The dongle's own temperature report: 0 ok, 1 warm, 2 hot (scans paused), 3 cold (paused).
    case heat(Int)
    /// The dongle's button stopped a scan (`wifi.stop` sent unasked).
    case stoppedByButton
    case error(String)
    case other(String)
}

/// Decodes one line from the dongle. Unknown lines become `.other` and are ignored.
public enum DongleCodec {
    private struct Line: Decodable {
        var r: String?
        var s: String?
        var b: String?
        var ch: Int?
        var rssi: Int?
        var sec: String?
        var a: String?
        var at: Int?
        var c: Int?
        var d: String?
        var n: Int?
        var stopped: Int?
        var fw: String?
        var name: String?
        var caps: [String]?
        var up: Int?
        var bles: Int?
        var bled: Int?
        var heat: Int?
        var m: String?
        var why: String?
        var h: Int?
        var id: Int?
        var i: Int?
        var of: Int?
        var heap: Int?
        var minheap: Int?
        var blelow: Int?
        var cmdd: Int?
        var dr: Int?
        var drops: Int?
        var rr: Int?
        var boot: Int?
        var advf: Int?
        var advh: Int?
        var wto: Int?
        var ci: Int?
        var cto: Int?
        var blet: Int?
        var blep: Int?
    }

    /// Signal strengths are small negative numbers; anything else is a faulty or hostile sender. Clamped so later
    /// arithmetic on them can never overflow.
    static func clampRSSI(_ v: Int) -> Int { min(max(v, -127), 20) }

    public static func decode(_ line: String) -> DongleMessage {
        guard line.first == "{", let data = line.data(using: .utf8),
              let l = try? JSONDecoder().decode(Line.self, from: data), let r = l.r else {
            return .other(line)
        }
        switch r {
        case "hello":
            return .hello(DongleHello(firmware: l.fw ?? "?", name: l.name ?? "Priv8 Dongle", capabilities: l.caps ?? []))
        case "wifi.net":
            guard let b = l.b, let rssi = l.rssi else { return .other(line) }
            return .wifi(WiFiBeacon(ssid: l.s ?? "", bssid: b.uppercased(), channel: min(max(l.ch ?? 0, 0), 255),
                                    rssi: clampRSSI(rssi), security: l.sec))
        case "wifi.done":
            return .wifiDone(count: l.n ?? 0, stopped: (l.stopped ?? 0) == 1, id: l.id)
        case "wifi.ch":
            return .wifiProgress(index: max(0, l.i ?? 0), of: max(0, l.of ?? 0))
        case "wifi.restart":
            return .wifiRestart(count: l.n ?? 0, id: l.id)
        case "busy":
            return .busy(count: max(0, l.n ?? 0))
        case "wifi.stop":
            return .stoppedByButton
        case "ble.adv":
            guard let a = l.a, let rssi = l.rssi else { return .other(line) }
            return .ble(BLEReport(address: a.uppercased(), addressType: min(max(l.at ?? 0, 0), 3), rssi: clampRSSI(rssi),
                                  connectable: (l.c ?? 0) == 1, dataHex: l.d ?? ""))
        case "ble.stop":
            return .bleStopped(reason: l.why ?? "")
        case "status":
            var health: DongleLinkHealth?
            if l.dr != nil || l.cto != nil || l.boot != nil {   // firmware 0.19.1+
                func count(_ v: Int?) -> Int { min(max(v ?? 0, 0), 1_000_000_000) }
                var h = DongleLinkHealth()
                h.dropReason = count(l.dr); h.drops = count(l.drops); h.resetReason = count(l.rr); h.boot = count(l.boot)
                h.advFailures = count(l.advf); h.advHealed = count(l.advh); h.scanTimeouts = count(l.wto)
                h.interval = count(l.ci); h.timeout = count(l.cto)
                health = h
            }
            return .status(DongleStatus(uptime: max(0, l.up ?? 0), bleHeard: max(0, l.bles ?? 0), bleDropped: max(0, l.bled ?? 0),
                                        heat: l.heat ?? 0, heap: l.heap, minHeap: l.minheap, lowMemory: (l.blelow ?? 0) == 1,
                                        memoryEmpties: l.blet.map { max(0, $0) }, memoryPauses: l.blep.map { max(0, $0) },
                                        commandsDropped: max(0, l.cmdd ?? 0), health: health))
        case "heat":
            return .heat(l.h ?? 0)
        case "error":
            return .error(l.m ?? "error")
        default:
            return .other(line)
        }
    }
}

/// Commands Watcher sends. Only read-only ones exist here on purpose: there is no way to
/// build `log.clear`, `pair.clear`, `found.set` or `wifi.watch` from this type.
public enum DongleCommand: Sendable, Equatable {
    case hello
    case status
    case bleScan(on: Bool)
    /// `id` (firmware 0.19.1+): said back on the `wifi.done` or `wifi.restart` that ends this sweep.
    case wifiScanAll(id: Int? = nil)
    case wifiScanQuick(channels: [Int], id: Int? = nil)
    case wifiStop
    case away

    public var line: String {
        switch self {
        case .hello: return #"{"c":"hello"}"#
        case .status: return #"{"c":"status"}"#
        case .bleScan(let on): return #"{"c":"ble.scan","on":\#(on ? 1 : 0)}"#
        case .wifiScanAll(let id): return #"{"c":"wifi.scan"\#(Self.idField(id))}"#
        case .wifiScanQuick(let channels, let id):
            let list = channels.prefix(8).map(String.init).joined(separator: ",")
            return #"{"c":"wifi.scan","chs":"\#(list)","ls":"quick"\#(Self.idField(id))}"#
        case .wifiStop: return #"{"c":"wifi.stop"}"#
        case .away: return #"{"c":"away"}"#
        }
    }

    private static func idField(_ id: Int?) -> String { id.map { #","id":\#(max(0, $0))"# } ?? "" }

    public var data: Data { Data((line + "\n").utf8) }
}
