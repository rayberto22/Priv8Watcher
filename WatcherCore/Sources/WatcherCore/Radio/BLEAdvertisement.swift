import Foundation

/// The parts of a Bluetooth LE advertisement Watcher matches on, parsed from the raw
/// AD structures (length, type, value…) the dongle forwards as hex.
public struct BLEAdvertisement: Sendable, Equatable, Codable {
    public var name: String?
    /// Bluetooth SIG company identifiers from manufacturer-specific data (0xFF), in order seen.
    public var companyIDs: [UInt16] = []
    /// Manufacturer data payload after the company ID, as hex, keyed by company ID.
    public var manufacturerData: [UInt16: String] = [:]
    /// Service UUIDs, uppercased. 16-bit ones as "XXXX", 32-bit as "XXXXXXXX", 128-bit in 8-4-4-4-12 form.
    public var serviceUUIDs: [String] = []
    /// Service data UUIDs (0x16, 0x20, 0x21).
    public var serviceDataUUIDs: [String] = []
    /// Service data payload (after the UUID) as hex, keyed by UUID.
    public var serviceData: [String: String] = [:]
    public var txPower: Int?
    public var appearance: UInt16?

    public init() {}

    public static func parse(hex: String) -> BLEAdvertisement {
        parse(bytes: Self.bytes(fromHex: hex))
    }

    public static func parse(bytes: [UInt8]) -> BLEAdvertisement {
        var ad = BLEAdvertisement()
        var i = 0
        while i < bytes.count {
            let len = Int(bytes[i])
            if len == 0 { i += 1; continue }   // padding between advertising data and scan response
            guard i + 1 + len <= bytes.count else { break }
            let type = bytes[i + 1]
            let value = Array(bytes[(i + 2)..<(i + 1 + len)])
            switch type {
            case 0x08, 0x09:
                let n = String(decoding: value, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                if type == 0x09 || ad.name == nil { ad.name = n }
            case 0xFF where value.count >= 2:
                let id = UInt16(value[0]) | UInt16(value[1]) << 8
                if !ad.companyIDs.contains(id) { ad.companyIDs.append(id) }
                // Advert and scan response may both carry the same company: keep both parts.
                ad.manufacturerData[id] = (ad.manufacturerData[id] ?? "") + hex(Array(value.dropFirst(2)))
            case 0x02, 0x03:
                ad.serviceUUIDs += stride(from: 0, to: value.count - 1, by: 2).map { uuid16(value, $0) }
            case 0x04, 0x05:
                ad.serviceUUIDs += stride(from: 0, to: value.count - 3, by: 4).map { uuid32(value, $0) }
            case 0x06, 0x07:
                ad.serviceUUIDs += stride(from: 0, to: value.count - 15, by: 16).map { uuid128(value, $0) }
            case 0x16 where value.count >= 2:
                ad.addServiceData(uuid16(value, 0), Array(value.dropFirst(2)))
            case 0x20 where value.count >= 4:
                ad.addServiceData(uuid32(value, 0), Array(value.dropFirst(4)))
            case 0x21 where value.count >= 16:
                ad.addServiceData(uuid128(value, 0), Array(value.dropFirst(16)))
            case 0x0A where value.count >= 1:
                ad.txPower = Int(Int8(bitPattern: value[0]))
            case 0x19 where value.count >= 2:
                ad.appearance = UInt16(value[0]) | UInt16(value[1]) << 8
            default:
                break
            }
            i += 1 + len
        }
        return ad
    }

    private mutating func addServiceData(_ uuid: String, _ payload: [UInt8]) {
        if !serviceDataUUIDs.contains(uuid) { serviceDataUUIDs.append(uuid) }
        serviceData[uuid] = (serviceData[uuid] ?? "") + Self.hex(payload)
    }

    /// A coarse fingerprint of what kind of device this is, without its address: company IDs and services.
    public var shape: String {
        let c = companyIDs.map { String(format: "%04X", $0) }.joined(separator: "+")
        let u = (serviceUUIDs + serviceDataUUIDs).joined(separator: "+")
        return "c:\(c)|s:\(u)|n:\(name == nil ? 0 : 1)"
    }

    // MARK: helpers

    static func bytes(fromHex hex: String) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var it = hex.makeIterator()
        while let hi = it.next(), let lo = it.next() {
            guard let v = UInt8(String([hi, lo]), radix: 16) else { break }
            out.append(v)
        }
        return out
    }

    static func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined() }

    private static func uuid16(_ v: [UInt8], _ i: Int) -> String { String(format: "%02X%02X", v[i + 1], v[i]) }
    private static func uuid32(_ v: [UInt8], _ i: Int) -> String {
        String(format: "%02X%02X%02X%02X", v[i + 3], v[i + 2], v[i + 1], v[i])
    }
    private static func uuid128(_ v: [UInt8], _ i: Int) -> String {
        let b = v[i..<(i + 16)].reversed().map { String(format: "%02X", $0) }
        let s = b.joined()
        let c = Array(s)
        return "\(String(c[0..<8]))-\(String(c[8..<12]))-\(String(c[12..<16]))-\(String(c[16..<20]))-\(String(c[20..<32]))"
    }
}
