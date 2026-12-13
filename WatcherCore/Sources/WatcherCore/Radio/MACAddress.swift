import Foundation

/// A 48-bit hardware address as the dongle prints it ("AA:BB:CC:DD:EE:FF").
public struct MACAddress: Sendable, Hashable, Codable, CustomStringConvertible {
    public let bytes: [UInt8]

    public init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 6 else { return nil }
        var out: [UInt8] = []
        for p in parts {
            guard p.count == 2, let v = UInt8(p, radix: 16) else { return nil }
            out.append(v)
        }
        bytes = out
    }

    public var description: String { bytes.map { String(format: "%02X", $0) }.joined(separator: ":") }

    /// First three bytes, "AA:BB:CC".
    public var oui: String { bytes.prefix(3).map { String(format: "%02X", $0) }.joined(separator: ":") }

    /// Bit 1 of the first byte: the address was made up locally (randomised phones, router
    /// sub-networks), so its first three bytes say nothing about the maker.
    public var isLocallyAdministered: Bool { bytes[0] & 0x02 != 0 }

    public var isMulticast: Bool { bytes[0] & 0x01 != 0 }

    /// True when the first three bytes can be looked up as a maker's registered prefix.
    /// For BLE pass the advertised address type: a random address (type 1) is never a vendor prefix.
    /// BLE address types as the ESP32 reports them: 0 public, 1 random, 2 public identity (a private address the
    /// dongle resolved with a bonded key), 3 random static identity. Only 0 and 2 carry a maker's prefix.
    public func hasVendorPrefix(bleAddressType: Int? = nil) -> Bool {
        if let t = bleAddressType, t != 0 && t != 2 { return false }
        return !isLocallyAdministered && !isMulticast
    }

    /// Types 2 and 3 only appear for devices bonded with the dongle: the owner's own phone, Mac, etc.
    public static func isOwnBondedDevice(bleAddressType: Int?) -> Bool { bleAddressType == 2 || bleAddressType == 3 }

    private var low24: Int { Int(bytes[3]) << 16 | Int(bytes[4]) << 8 | Int(bytes[5]) }

    /// Probably the same physical box: one unit's BLE and WiFi radios (last 3 bytes within 2, or 0x800000 apart),
    /// or a router's extra networks (a locally administered address whose bytes 2–6 match the real one).
    public func isSibling(of o: MACAddress) -> Bool {
        if self == o { return true }
        if bytes[1...5] == o.bytes[1...5], isLocallyAdministered != o.isLocallyAdministered { return true }
        if bytes[1...2] == o.bytes[1...2], isLocallyAdministered || o.isLocallyAdministered,
           abs(low24 - o.low24) <= 2 { return true }
        guard oui == o.oui else { return false }
        let d = abs(low24 - o.low24)
        return d <= 2 || d == 0x800000 || abs(d - 0x800000) <= 2
    }
}
