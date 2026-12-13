import Foundation

/// Joins the dongle's ~100-byte Bluetooth notifications back into whole lines.
/// Same rules as Priv8Scout's `ProbeLineBuffer`: split on `\n`, drop a trailing `\r`,
/// decode lossily (an SSID is 32 arbitrary bytes), and drop a line that never ends.
public struct LineBuffer: Sendable {
    private var pending = Data()
    private let maxLine: Int

    public init(maxLine: Int = 4096) { self.maxLine = maxLine }

    public mutating func append(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            var line = pending[pending.startIndex..<newline]
            if line.last == 0x0D { line = line.dropLast() }
            pending.removeSubrange(pending.startIndex...newline)
            if !line.isEmpty { lines.append(String(decoding: line, as: UTF8.self)) }
        }
        if pending.count > maxLine { pending.removeAll() }
        return lines
    }

    public mutating func reset() { pending.removeAll() }
}
