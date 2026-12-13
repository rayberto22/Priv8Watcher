import CoreBluetooth
import Foundation
import os
import WatcherCore

/// The real dongle over CoreBluetooth. Ported from Priv8Scout's `BLEProbeLink` (pairing gate, timeouts,
/// identity checks), with what a car app needs on top:
/// - created at launch with a restore identifier, so iOS can relaunch Watcher when the dongle comes back;
/// - connects to a dongle another app (Priv8Scout) already holds, via `retrieveConnectedPeripherals`;
/// - reconnects forever while a drive wants it (a pending `connect` never times out and costs nothing);
/// - after a drop, a reconnect that hasn't finished in 20 s is started over, every other time with a fresh scan
///   (twice on 5 Dec a pending connect after a second quick drop never finished; the scan also logs whether the
///   dongle is advertising at all).
///
/// Callbacks arrive on the main queue (`queue: nil`); the nonisolated delegate methods hop with
/// `MainActor.assumeIsolated`, exactly as BLEProbeLink does.
@MainActor
final class BLEDongleLink: NSObject, DongleLink {
    var onEvent: ((DongleLinkEvent) -> Void)?
    private(set) var state: DongleLinkState = .idle
    let isDemo = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandCharacteristic: CBCharacteristic?
    private var buffer = LineBuffer()
    private var wantsConnection = false
    private var awaitingPairing = false
    private var pairingTimeout: Task<Void, Never>?
    private var pairingNotice: Task<Void, Never>?
    private var pendingCommands: [DongleCommand] = []
    private var restored: [CBPeripheral] = []

    private static let service = CBUUID(string: DongleProtocol.serviceUUID)
    private static let commandUUID = CBUUID(string: DongleProtocol.commandUUID)
    private static let responseUUID = CBUUID(string: DongleProtocol.responseUUID)
    private static let lastUsedKey = "dongle.lastUsedID"
    static var hasRememberedDongle: Bool { UserDefaults.standard.string(forKey: lastUsedKey) != nil }
    static let restoreIdentifier = (Bundle.main.bundleIdentifier ?? "Watcher") + ".central"
    private let log = Log("Dongle")

    override init() {
        super.init()
        // Created at launch (AppDelegate), never lazily: a background relaunch for Bluetooth shows no view.
        central = CBCentralManager(delegate: self, queue: nil, options: [
            CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier,
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    static var lastUsedID: UUID? {
        UserDefaults.standard.string(forKey: lastUsedKey).flatMap(UUID.init(uuidString:))
    }

    /// Once a dongle has been used, Watcher accepts only that one: anything else advertising the dongle's service
    /// (a copy-cat nearby could feed made-up results, or nothing at all) is ignored. Until then, the first one found.
    private func isOurs(_ p: CBPeripheral) -> Bool { Self.lastUsedID.map { $0 == p.identifier } ?? true }
    private var ignoredOthers: Set<UUID> = []

    /// Settings → "Pair a different dongle": forget the one used so far; the next connect takes the first dongle found.
    func forgetDongle() {
        disconnect()
        UserDefaults.standard.removeObject(forKey: Self.lastUsedKey)
        ignoredOthers.removeAll()
        log.notice("dongle forgotten: the next connect pairs with the first dongle found")
    }

    func connect() {
        wantsConnection = true
        if peripheral != nil { return }
        if central.state == .poweredOn { findDongle() }
        // Otherwise centralManagerDidUpdateState does it.
    }

    func disconnect() {
        wantsConnection = false
        retry?.cancel()
        watchdog?.cancel()
        pairingTimeout?.cancel()
        pairingNotice?.cancel()
        if central.state == .poweredOn { central.stopScan() }
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        reset()
        set(.idle)
    }

    func send(_ command: DongleCommand) {
        guard let peripheral, let commandCharacteristic else {
            // Only small, idempotent commands wait for the link; scans are re-sent by the scheduler.
            if command == .hello || command == .bleScan(on: true) { pendingCommands.append(command) }
            return
        }
        write(command, peripheral, commandCharacteristic)
    }

    private func write(_ command: DongleCommand, _ p: CBPeripheral, _ c: CBCharacteristic) {
        let type: CBCharacteristicWriteType = c.properties.contains(.write) ? .withResponse : .withoutResponse
        p.writeValue(command.data, for: c, type: type)
    }

    private func set(_ s: DongleLinkState) {
        guard s != state else { return }
        state = s
        onEvent?(.state(s))
    }

    private func reset() {
        peripheral?.delegate = nil
        peripheral = nil
        commandCharacteristic = nil
        awaitingPairing = false
        pendingCommands.removeAll()
        buffer.reset()
    }

    /// Order: a dongle already connected (by Priv8Scout or a restore), then the one used last, then a scan.
    private func findDongle() {
        guard wantsConnection, peripheral == nil else { return }
        let known = restored + central.retrieveConnectedPeripherals(withServices: [Self.service])
        if let p = known.first(where: isOurs) {
            restored.removeAll()
            begin(p)
            return
        }
        if let id = Self.lastUsedID, let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            begin(p)
            return
        }
        set(.searching)
        central.scanForPeripherals(withServices: [Self.service])
    }

    private func begin(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        buffer.reset()
        set(.connecting(name(p)))
        // A pending connect never times out: it completes whenever the dongle is back (car started).
        central.connect(p, options: nil)
    }

    private func name(_ p: CBPeripheral) -> String { p.name ?? "Priv8 Dongle" }

    private var retry: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var lastDataAt: Date?
    private var connectedAt: Date?
    private var scanningAfterDrop = false

    /// Runs from a drop until connected again: every 20 s, start the reconnect over.
    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled, self.wantsConnection else { return }
                if case .connected = self.state { return }
                round += 1
                self.restartSearch(round: round)
            }
        }
    }

    private func restartSearch(round: Int) {
        // Someone is typing the pairing code: that has its own 85 s limit.
        if awaitingPairing { return }
        // The radio link is up and set-up (services, encryption) is under way: give it one more round.
        if let p = peripheral, p.state == .connected, round % 2 == 1 { return }
        retry?.cancel()
        if let p = peripheral {
            peripheral = nil   // so its late callbacks are ignored
            central.cancelPeripheralConnection(p)
        }
        reset()
        guard central.state == .poweredOn else { return }
        if round % 2 == 1 {
            log.notice("reconnect not done in 20 s: scanning for the dongle (try \(round))")
            scanningAfterDrop = true
            central.scanForPeripherals(withServices: [Self.service])
        } else {
            log.notice("reconnect not done in 20 s: connecting again (try \(round))")
            central.stopScan()
            findDongle()
        }
    }

    private func connectedAgain() {
        watchdog?.cancel()
        watchdog = nil
        scanningAfterDrop = false
    }

    /// The link failed or dropped. Reconnect (a pending connect waits for the dongle at no cost), after a short pause
    /// when the connect itself failed so a refusing dongle isn't hammered.
    private func dropped(_ p: CBPeripheral, reason: String, backOff: Bool = false) {
        commandCharacteristic = nil
        awaitingPairing = false
        pairingTimeout?.cancel()
        pairingNotice?.cancel()
        buffer.reset()
        guard wantsConnection else { reset(); set(.idle); return }
        // How long the dongle had been silent tells a real 6 s time-out from a link that was never stable.
        let quiet = lastDataAt.map { String(format: "%.1f s after its last data", Date().timeIntervalSince($0)) } ?? "no data received"
        let up = connectedAt.map { String(format: ", %.0f s after connecting", Date().timeIntervalSince($0)) } ?? ""
        log.notice("Dongle dropped: \(reason) (\(quiet)\(up))")
        lastDataAt = nil
        connectedAt = nil
        set(.reconnecting(name(p)))
        startWatchdog()
        if p.state == .connected || p.state == .connecting {
            central.cancelPeripheralConnection(p)   // didDisconnect comes back here and reconnects
            return
        }
        retry?.cancel()
        retry = Task { [weak self] in
            if backOff { try? await Task.sleep(for: .seconds(3)) }
            guard let self, !Task.isCancelled, self.wantsConnection, self.peripheral === p else { return }
            self.central.connect(p, options: nil)
        }
    }

    private func pairingFailed(_ p: CBPeripheral, _ message: String) {
        wantsConnection = false
        retry?.cancel()
        watchdog?.cancel()
        pairingTimeout?.cancel()
        pairingNotice?.cancel()
        log.notice("dongle not usable: \(message)")
        central.cancelPeripheralConnection(p)
        reset()
        set(.failed(message))
    }

    nonisolated private static func pairingProblem(_ error: Error) -> String? {
        let e = error as NSError
        if e.domain == CBErrorDomain {
            switch CBError.Code(rawValue: e.code) {
            case .peerRemovedPairingInformation:
                return "The dongle no longer remembers this iPhone. In Settings → Bluetooth, forget the dongle, then connect again and type the six digits on its screen."
            case .encryptionTimedOut:
                return "Pairing took too long. Connect again and type the six digits on the dongle's screen."
            default:
                break
            }
        }
        if e.domain == CBATTErrorDomain,
           let c = CBATTError.Code(rawValue: e.code), [.insufficientAuthentication, .insufficientEncryption, .insufficientAuthorization].contains(c) {
            return "The dongle only talks to paired devices. Connect again and type the six digits on its screen."
        }
        return nil
    }
}

extension BLEDongleLink: CBCentralManagerDelegate {
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        MainActor.assumeIsolated {
            // Runs inside CBCentralManager.init, before poweredOn: keep them, act later.
            restored = peripherals
            for p in peripherals { p.delegate = self }
            if !peripherals.isEmpty { wantsConnection = true }
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        MainActor.assumeIsolated {
            switch s {
            case .poweredOn: findDongle()
            case .poweredOff: reset(); set(.unavailable("Bluetooth is off"))
            case .resetting: reset(); set(.unavailable("Bluetooth is restarting…"))
            case .unauthorized: reset(); set(.unavailable("Bluetooth permission is off for Watcher"))
            case .unsupported: reset(); set(.unavailable("This device has no Bluetooth (use Demo mode)"))
            default: break
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard wantsConnection, self.peripheral == nil else { return }
            guard isOurs(peripheral) else {
                if ignoredOthers.insert(peripheral.identifier).inserted {
                    log.notice("ignored a device advertising as a dongle that isn't the one Watcher uses (Settings → Pair a different dongle)")
                }
                return
            }
            if scanningAfterDrop {
                scanningAfterDrop = false
                log.notice("scan found the dongle advertising (signal \(RSSI.intValue) dBm): connecting")
            }
            begin(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            peripheral.discoverServices([Self.service])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let refusal = error.flatMap(Self.pairingProblem)
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            if let refusal { pairingFailed(peripheral, refusal); return }
            dropped(peripheral, reason: "connect failed", backOff: true)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "closed"
        let refusal = error.flatMap(Self.pairingProblem)
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            if let refusal { pairingFailed(peripheral, refusal); return }
            dropped(peripheral, reason: reason)
        }
    }
}

extension BLEDongleLink: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            guard let s = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
                pairingFailed(peripheral, "That device isn't a Priv8 dongle.")
                return
            }
            peripheral.discoverCharacteristics([Self.commandUUID, Self.responseUUID], for: s)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            let chars = service.characteristics ?? []
            guard let cmd = chars.first(where: { $0.uuid == Self.commandUUID }),
                  let resp = chars.first(where: { $0.uuid == Self.responseUUID }) else {
                pairingFailed(peripheral, "The dongle's firmware is missing something Watcher needs.")
                return
            }
            commandCharacteristic = cmd
            // The pairing gate (firmware 0.19), the same as Priv8Scout's: the first read is refused until this iPhone is
            // paired, which makes iOS show its "enter the code" box; the answer comes once the six digits on the
            // dongle's screen are typed. Pairing belongs to the iPhone, not the app: paired in Priv8Scout (or here)
            // once, the read just succeeds in both.
            if resp.properties.contains(.read) {
                awaitingPairing = true
                // No answer in 1.5 s: it isn't paired yet and iOS is asking for the code. Say so on screen.
                pairingNotice?.cancel()
                pairingNotice = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard let self, !Task.isCancelled, self.awaitingPairing, self.peripheral === peripheral else { return }
                    self.log.notice("the dongle is waiting for pairing (six digits on its screen)")
                    self.set(.pairing(self.name(peripheral)))
                }
                pairingTimeout?.cancel()
                pairingTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(85))   // the dongle itself gives up at 90 s
                    guard let self, !Task.isCancelled, self.awaitingPairing, self.peripheral === peripheral else { return }
                    self.pairingFailed(peripheral, "Pairing didn't finish. Connect again and type the six digits on the dongle's screen.")
                }
                peripheral.readValue(for: resp)
            } else {
                peripheral.setNotifyValue(true, for: resp)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, characteristic.uuid == Self.responseUUID else { return }
            guard error == nil, characteristic.isNotifying, let cmd = commandCharacteristic else {
                if error != nil { dropped(peripheral, reason: "notify failed") }
                return
            }
            pairingTimeout?.cancel()
            connectedAgain()
            connectedAt = Date()
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.lastUsedKey)
            set(.connected(name(peripheral)))
            for c in pendingCommands { write(c, peripheral, cmd) }
            pendingCommands.removeAll()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let data = characteristic.value
        let refusal = error.flatMap(Self.pairingProblem)
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, characteristic.uuid == Self.responseUUID else { return }
            if awaitingPairing {
                awaitingPairing = false
                pairingNotice?.cancel()
                if let refusal { pairingFailed(peripheral, refusal) } else { peripheral.setNotifyValue(true, for: characteristic) }
                return
            }
            guard let data else { return }
            lastDataAt = Date()
            for line in buffer.append(data) {
                onEvent?(.message(DongleCodec.decode(line), line: line))
            }
        }
    }
}
