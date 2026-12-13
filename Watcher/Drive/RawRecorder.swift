import Foundation
import WatcherCore

/// Writes everything the dongle says during a drive to `raw.tsv` in the drive's folder, in the same format as the
/// home capture ("seconds since the drive started <TAB> line"), so a drive can be replayed against new rules later.
/// GPS fixes, marks and alerts go in as `GPS`, `MARK` and `ALERT` lines, which a replay skips. Written in chunks:
/// if the app is killed, at most the last few seconds are lost.
@MainActor
final class RawRecorder {
    let url: URL
    private let start: Date
    private var handle: FileHandle?
    private var buffer = ""
    private var lastFlush = Date()

    init?(url: URL, driveStart: Date) {
        self.url = url
        start = driveStart
        let fm = FileManager.default
        let protection: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: protection)
        if !fm.fileExists(atPath: url.path) {
            let header = "# Watcher raw capture. Drive started \(driveStart.formatted(.iso8601)).\n"
            guard fm.createFile(atPath: url.path, contents: Data(header.utf8), attributes: protection) else { return nil }
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? h.seekToEnd()   // a resumed drive carries on in the same file
        handle = h
    }

    func line(_ text: String, at t: Date = Date()) {
        buffer += String(format: "%9.2f\t", t.timeIntervalSince(start)) + text + "\n"
        if buffer.utf8.count > 32_768 || t.timeIntervalSince(lastFlush) > 5 { flush() }
    }

    func gps(_ p: GeoPoint, at t: Date = Date()) {
        line(String(format: "GPS\t{\"lat\":%.6f,\"lon\":%.6f,\"v\":%.1f,\"acc\":%.0f}",
                    p.latitude, p.longitude, p.speed ?? -1, p.accuracy ?? -1), at: t)
    }

    /// Called every second: write out anything older than 5 s, even when nothing new arrives.
    func flushIfDue(_ now: Date) {
        if now.timeIntervalSince(lastFlush) > 5 { flush() }
    }

    func flush() {
        lastFlush = Date()
        guard !buffer.isEmpty, let handle else { return }
        try? handle.write(contentsOf: Data(buffer.utf8))
        buffer = ""
    }

    func close() {
        flush()
        try? handle?.close()
        handle = nil
    }
}
