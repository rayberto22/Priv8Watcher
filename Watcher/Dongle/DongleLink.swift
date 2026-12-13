import Foundation
import WatcherCore

enum DongleLinkState: Equatable, Sendable {
    case idle
    case unavailable(String)
    case searching
    case connecting(String)
    /// The dongle is waiting for this iPhone to be paired: iOS is asking for the six digits on the dongle's screen.
    case pairing(String)
    case connected(String)
    case reconnecting(String)
    case failed(String)

    var isConnected: Bool { if case .connected = self { return true }; return false }
    var isPairing: Bool { if case .pairing = self { return true }; return false }
    var failure: String? { if case .failed(let why) = self { return why }; return nil }

    var title: String {
        switch self {
        case .idle: return "Not connected"
        case .unavailable(let why): return why
        case .searching: return "Looking for the dongle…"
        case .connecting(let n): return "Connecting to \(n)…"
        case .pairing(let n): return "Pairing with \(n): type the six digits on its screen"
        case .connected(let n): return "Connected to \(n)"
        case .reconnecting(let n): return "Lost \(n), reconnecting…"
        case .failed(let why): return why
        }
    }
}

enum DongleLinkEvent: Sendable {
    case state(DongleLinkState)
    /// A decoded line, and the line itself (for the raw drive recording).
    case message(DongleMessage, line: String)
}

/// The dongle as the rest of the app sees it: the real Bluetooth link or the replay used for demos.
/// Everything happens on the main actor and events are delivered synchronously, in order.
@MainActor
protocol DongleLink: AnyObject {
    var onEvent: ((DongleLinkEvent) -> Void)? { get set }
    var state: DongleLinkState { get }
    var isDemo: Bool { get }
    func connect()
    func disconnect()
    func send(_ command: DongleCommand)
    /// Forget which dongle was used, so a different one can be paired.
    func forgetDongle()
}
