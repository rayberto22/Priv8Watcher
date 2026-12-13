import Foundation
import WatcherCore
import MetricKit
import os

/// A plain-text debug log kept on the phone, so a problem can be looked at after the fact:
/// Application Support/Watcher/Logs/debug.log (rolled over at 1 MB, three old files kept, about 4 MB in all).
/// It goes into the "Prepare data for tuning" zip and can be copied off over USB.
///
/// It also keeps crashes: an uncaught exception's reason and stack are written the moment it happens, and the crash
/// reports iOS hands over on the next launch (MetricKit) are saved next to the log as crash-*.json.
/// Only app events go in it: no device addresses, network names or places.
final class DebugLog: @unchecked Sendable {
    static let shared = DebugLog()

    let dir: URL
    var url: URL { dir.appendingPathComponent("debug.log") }
    private let queue = DispatchQueue(label: "Watcher.debuglog")
    private var handle: FileHandle?
    private var size: UInt64 = 0
    private static let maxSize: UInt64 = 1_000_000
    private static let keep = 3
    private let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    init(dir: URL = DriveStore.defaultRootForLogs()) {
        self.dir = dir
    }

    func write(_ category: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(category)] \(message)\n"
        queue.async { self.append(line) }
    }

    /// Waits until the line is on disk: for a crash, when there is no later.
    func writeNow(_ category: String, _ message: String) {
        let line = "\(stamp.string(from: Date())) [\(category)] \(message)\n"
        queue.sync { self.append(line); try? self.handle?.synchronize() }
    }

    private func append(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        if handle == nil { open() }
        if size + UInt64(data.count) > Self.maxSize { roll() }
        guard let handle else { return }
        do { try handle.write(contentsOf: data); size += UInt64(data.count) } catch { self.handle = nil }
    }

    private func open() {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil,
                          attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        }
        handle = try? FileHandle(forWritingTo: url)
        size = (try? handle?.seekToEnd()) ?? 0
    }

    private func roll() {
        try? handle?.close()
        handle = nil
        let fm = FileManager.default
        func old(_ i: Int) -> URL { dir.appendingPathComponent("debug.\(i).log") }
        try? fm.removeItem(at: old(Self.keep))
        for i in stride(from: Self.keep - 1, through: 1, by: -1) { try? fm.moveItem(at: old(i), to: old(i + 1)) }
        try? fm.moveItem(at: url, to: old(1))
        open()
    }

    // MARK: crashes

    /// Call once, first thing at launch.
    func installCrashCapture() {
        NSSetUncaughtExceptionHandler { e in
            let stack = e.callStackSymbols.prefix(40).joined(separator: "\n    ")
            DebugLog.shared.writeNow("CRASH", "uncaught \(e.name.rawValue): \(e.reason ?? "no reason")\n    \(stack)")
        }
        MXMetricManager.shared.add(crashReceiver)
        queue.async { self.pruneCrashReports() }
    }

    /// Crash reports are about 100 KB each and nothing else removes them: keep the newest 10.
    private func pruneCrashReports(keep: Int = 10) {
        let fm = FileManager.default
        let reports = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("crash-") && $0.hasSuffix(".json") }
            .sorted()   // the name starts with the date
        for name in reports.dropLast(keep) { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
    }

    private lazy var crashReceiver = CrashReceiver(log: self)

    fileprivate func save(_ diagnostics: MXDiagnosticPayload) {
        let crashes = diagnostics.crashDiagnostics ?? []
        let hangs = diagnostics.hangDiagnostics ?? []
        guard !crashes.isEmpty || !hangs.isEmpty else { return }
        let name = "crash-\(stamp.string(from: diagnostics.timeStampEnd).replacingOccurrences(of: ":", with: "-")).json"
        try? diagnostics.jsonRepresentation().write(to: dir.appendingPathComponent(name), options: .atomic)
        for c in crashes {
            write("CRASH", "iOS crash report \(name): \(c.exceptionType?.description ?? "-") signal \(c.signal?.description ?? "-") "
                  + "\(c.exceptionReason?.composedMessage ?? c.terminationReason ?? "") (app \(c.applicationVersion))")
        }
        if !hangs.isEmpty { write("CRASH", "iOS hang report \(name): \(hangs.count) hang(s)") }
    }
}

private final class CrashReceiver: NSObject, MXMetricManagerSubscriber {
    weak var log: DebugLog?
    init(log: DebugLog) { self.log = log }
    func didReceive(_ payloads: [MXDiagnosticPayload]) { payloads.forEach { log?.save($0) } }
}

extension DriveStore {
    /// Where the debug log lives: beside the drives, so the tuning zip carries it.
    static func defaultRootForLogs() -> URL { defaultRoot().appendingPathComponent("Logs", isDirectory: true) }
}

/// Logs to the system log (Console.app) and to the debug log file at once.
struct Log: Sendable {
    let category: String
    private let os: Logger
    init(_ category: String) {
        self.category = category
        os = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Watcher", category: category)
    }
    func notice(_ message: String) { os.notice("\(message, privacy: .public)"); DebugLog.shared.write(category, message) }
    func error(_ message: String) { os.error("\(message, privacy: .public)"); DebugLog.shared.write(category, "ERROR " + message) }
}
