import Foundation

/// IEEE OUI → organisation name, from the bundled public registry. Used to label devices in the
/// log so the owner can spot new gear worth a signature. Loaded once, lazily.
public final class VendorDirectory: Sendable {
    public static let shared = VendorDirectory()

    private let table: [String: String]

    public init(tsv: String? = nil) {
        let text = tsv ?? Bundle.module.url(forResource: "oui", withExtension: "tsv")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        var t: [String: String] = [:]
        t.reserveCapacity(40_000)
        for line in text.split(separator: "\n") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let key = String(line[..<tab]).uppercased()
            guard key.count == 6 else { continue }
            t[key] = String(line[line.index(after: tab)...])
        }
        table = t
    }

    /// Vendor for a MAC address, or nil when its prefix isn't a registered one.
    public func vendor(for mac: MACAddress, bleAddressType: Int? = nil) -> String? {
        guard mac.hasVendorPrefix(bleAddressType: bleAddressType) else { return nil }
        return table[mac.oui.replacingOccurrences(of: ":", with: "")]
    }

    public var count: Int { table.count }
}
