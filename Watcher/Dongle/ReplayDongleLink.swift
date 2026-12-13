import Foundation
import WatcherCore

/// Plays back a real capture from the owner's dongle (at home: no police) in a loop, with a **made-up** scene
/// spliced in, so the whole app can be tried in the Simulator or on the desk without a car.
///
/// Script per 200-second loop (all synthetic, addresses invented):
///   25–65 s   an Axon Signal Vehicle advert every 2 s, signal rising then falling, plus a Cradlepoint router
///   100 s     a Flock camera hotspot
///   150 s     a generic Axon company-ID device (weak evidence)
@MainActor
final class ReplayDongleLink: DongleLink {
    var onEvent: ((DongleLinkEvent) -> Void)?
    private(set) var state: DongleLinkState = .idle
    let isDemo = true

    private var lines: [(offset: Double, line: String)] = []
    private var task: Task<Void, Never>?
    private var bleOn = false
    private let speed: Double
    // The pretend dongle answers like firmware 0.19.1: link health in `status`, scan ids, sweep progress.
    private let startedAt = Date()
    private var linkUpAt = Date()
    private var drops = 0
    private static let loopLength = 200.0

    init(speed: Double = 1) {
        self.speed = max(0.5, min(20, speed))
        if let url = Bundle.main.url(forResource: "home-capture", withExtension: "tsv"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            for row in text.split(separator: "\n") {
                let parts = row.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2, let t = Double(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
                let line = String(parts[1])
                guard line.contains("\"ble.adv\"") || line.contains("\"wifi.net\"") else { continue }
                lines.append((t.truncatingRemainder(dividingBy: Self.loopLength), line))
            }
        }
        lines += Self.script()
        lines.sort { $0.offset < $1.offset }
    }

    func connect() {
        guard task == nil else { return }
        set(.connecting("Sample Dongle"))
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled else { return }
            // `-WatcherDemoPairing`: show the one-time pairing step for 8 s first, to see that screen without a dongle.
            if ProcessInfo.processInfo.arguments.contains("-WatcherDemoPairing") {
                self.set(.pairing("Sample Dongle"))
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled else { return }
            }
            self.linkUpAt = Date()
            self.set(.connected("Sample Dongle"))
            // `-WatcherDemoDrop`: 20 s in, the link goes silent for 6 s and comes back, to try the reconnect path.
            if ProcessInfo.processInfo.arguments.contains("-WatcherDemoDrop") {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    guard let self, self.state.isConnected else { return }
                    self.drops += 1
                    self.set(.reconnecting("Sample Dongle"))
                    try? await Task.sleep(for: .seconds(6))
                    guard self.task != nil else { return }
                    self.linkUpAt = Date()
                    self.set(.connected("Sample Dongle"))
                }
            }
            await self.run()
        }
    }

    func forgetDongle() {}

    func disconnect() {
        task?.cancel()
        task = nil
        bleOn = false
        set(.idle)
    }

    func send(_ command: DongleCommand) {
        switch command {
        case .hello:
            emit(#"{"r":"hello","v":1,"fw":"0.19.1","name":"Sample Dongle","caps":["ble","wifi.channels","listen"]}"#)
        case .bleScan(let on):
            bleOn = on
            // `-WatcherDemoMemoryPause`: like the dongle short of memory in a crowd (an airport), listening stops
            // 2 s after each start, to try Watcher's back-off.
            if on, ProcessInfo.processInfo.arguments.contains("-WatcherDemoMemoryPause") {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard let self, self.bleOn else { return }
                    self.bleOn = false
                    self.emit(#"{"r":"ble.stop","why":"memory"}"#)
                }
            }
        case .status:
            // The 6-second time-out is "granted" 1.5 s after the link comes up, as on the desk with the real one.
            let cto = Date().timeIntervalSince(linkUpAt) > 1.5 ? 6000 : 720
            emit(#"{"r":"status","up":\#(Int(Date().timeIntervalSince(startedAt))),"heap":58800,"minheap":53700,"bles":0,"bled":0,"blelow":0,"cmdd":0,"heat":0,"dr":\#(drops > 0 ? 8 : 0),"drops":\#(drops),"rr":1,"boot":1,"advf":0,"advh":0,"adv":0,"wto":0,"ci":60,"cto":\#(cto)}"#)
        case .wifiScanQuick(_, let id), .wifiScanAll(let id):
            // The replay's WiFi lines arrive on their own schedule; finish the "scan" shortly.
            let idField = id.map { #","id":\#($0)"# } ?? ""
            emit(#"{"r":"wifi.ch","ch":1,"i":1,"of":8}"#)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5 / (self?.speed ?? 1)))
                self?.emit(#"{"r":"wifi.done","n":0\#(idField)}"#)
            }
        case .wifiStop, .away:
            break
        }
    }

    private func set(_ s: DongleLinkState) {
        state = s
        onEvent?(.state(s))
    }

    private func emit(_ line: String) {
        guard state.isConnected else { return }   // nothing is heard while the link is down
        onEvent?(.message(DongleCodec.decode(line), line: line))
    }

    private func run() async {
        var loopStart = ContinuousClock.now
        var index = 0
        while !Task.isCancelled {
            let elapsed = (ContinuousClock.now - loopStart) / .seconds(1) * speed
            if elapsed >= Self.loopLength { loopStart = .now; index = 0; continue }
            while index < lines.count, lines[index].offset <= elapsed {
                let line = lines[index].line
                if bleOn || !line.contains("\"ble.adv\"") { emit(line) }
                index += 1
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: the made-up scene

    private static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined() }

    private static func script() -> [(Double, String)] {
        var out: [(Double, String)] = []
        // Axon Signal Vehicle: flags + manufacturer data (0x034D) "\u{02}X87DEMO01".
        let serial = Array("X87DEMO01".utf8)
        let adv = hex([0x02, 0x01, 0x06, UInt8(3 + 1 + serial.count), 0xFF, 0x4D, 0x03, 0x02] + serial)
        for k in 0..<20 {
            let t = 25.0 + Double(k) * 2
            let rssi = -88 + min(k, 19 - k) * 3
            out.append((t, #"{"r":"ble.adv","a":"D4:5A:00:00:DE:01","at":1,"rssi":\#(rssi),"c":0,"d":"\#(adv)"}"#))
        }
        for t in [30.0, 45, 60] {
            out.append((t, #"{"r":"wifi.net","s":"IBR900-d3m","b":"00:30:44:DE:00:01","ch":44,"rssi":-74,"sec":"wpa2"}"#))
        }
        out.append((100, #"{"r":"wifi.net","s":"Flock-DE0001","b":"B4:1E:52:DE:00:01","ch":6,"rssi":-70,"sec":"wpa2"}"#))
        let generic = hex([0x02, 0x01, 0x06, 0x05, 0xFF, 0x4D, 0x03, 0x01, 0x07])
        for k in 0..<5 {
            out.append((150 + Double(k) * 2, #"{"r":"ble.adv","a":"D4:5A:00:00:DE:02","at":1,"rssi":-80,"c":1,"d":"\#(generic)"}"#))
        }
        return out
    }
}
