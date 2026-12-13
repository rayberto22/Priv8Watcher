import CryptoKit
import Foundation

/// One line per distinct device heard during a drive, matched or not. This is how the owner finds gear
/// that isn't in the catalog yet: look at what was around when a confirmed incident happened.
public struct DeviceSummary: Sendable, Codable, Equatable, Identifiable {
    public var id: String { key }
    public var key: String
    public var medium: Sighting.Medium
    public var address: String
    public var addressType: Int?
    public var vendor: String?
    public var name: String?
    public var ssid: String?
    public var channel: Int?
    public var companyIDs: [UInt16]
    public var serviceUUIDs: [String]
    public var firstSeen: Date
    public var lastSeen: Date
    public var count: Int
    public var maxRSSI: Int
    public var maxLocation: GeoPoint?
    public var signatureIDs: [String]
    /// One raw advert kept (the first), for building new signatures later.
    public var sampleHex: String?
    /// True once the address, names and place were replaced by a keyed hash (privacy trim).
    public var redacted: Bool? = nil
}

/// Counts of random-address Bluetooth devices nobody needs by address: "how many of this kind were around".
public struct ShapeCount: Sendable, Codable, Equatable {
    public var shape: String
    public var count: Int
    public var sightings: Int
    public var firstSeen: Date
    public var lastSeen: Date
}

public struct DeviceLog: Sendable, Codable, Equatable {
    public private(set) var devices: [String: DeviceSummary] = [:]
    public private(set) var overflow = 0
    public private(set) var shapes: [String: ShapeCount] = [:]
    public var cap: Int

    /// How many matched devices may still be added once the log is full.
    public static let matchedAllowance = 1000

    public init(cap: Int = 5000) { self.cap = cap }

    public mutating func record(_ s: Sighting, location: GeoPoint?, signatureIDs: [String], vendor: String?) {
        let key = s.emitterKey
        if var d = devices[key] {
            d.lastSeen = max(d.lastSeen, s.time)
            d.count += 1
            if s.rssi > d.maxRSSI { d.maxRSSI = s.rssi; d.maxLocation = location ?? d.maxLocation }
            if d.name == nil { d.name = s.advertisement?.name }
            for id in signatureIDs where !d.signatureIDs.contains(id) { d.signatureIDs.append(id) }
            devices[key] = d
            return
        }
        // Full: unmatched devices are only counted. A device that matched a rule is always kept (a hit needs its
        // details, and the learning reads its address type).
        // That allowance has its own limit, so a flood of made-up "matching" broadcasts can't grow the log for ever.
        guard devices.count < cap || (!signatureIDs.isEmpty && devices.count < cap + Self.matchedAllowance) else { overflow += 1; return }
        devices[key] = DeviceSummary(
            key: key, medium: s.medium, address: s.address, addressType: s.addressType, vendor: vendor,
            name: s.advertisement?.name, ssid: s.ssid, channel: s.channel,
            companyIDs: s.advertisement?.companyIDs ?? [], serviceUUIDs: s.advertisement?.serviceUUIDs ?? [],
            firstSeen: s.time, lastSeen: s.time, count: 1, maxRSSI: s.rssi, maxLocation: location,
            signatureIDs: signatureIDs, sampleHex: s.rawHex)
    }

    /// Privacy trim. Devices that matched nothing, went quiet before `cutoff`, and weren't around any of the
    /// protected windows (incidents and marks, ±60 s, any address type — so new gear can still be discovered):
    /// - random-address Bluetooth devices become a count per advert shape, with no address;
    /// - everything else keeps its vendor prefix, but the address, name and SSID become a keyed hash and the
    ///   place and raw advert are dropped.
    public mutating func trim(before cutoff: Date, protecting windows: [ClosedRange<Date>], key: SymmetricKey) {
        for (k, d) in devices where d.redacted != true && d.signatureIDs.isEmpty && d.lastSeen < cutoff {
            if windows.contains(where: { $0.overlaps(d.firstSeen...d.lastSeen) }) { continue }
            devices[k] = nil
            if d.medium == .ble && d.addressType == 1 {
                let c = d.companyIDs.map { String(format: "%04X", $0) }.joined(separator: "+")
                let shape = "c:\(c)|s:\(d.serviceUUIDs.joined(separator: "+"))|n:\(d.name == nil ? 0 : 1)"
                var sc = shapes[shape] ?? ShapeCount(shape: shape, count: 0, sightings: 0, firstSeen: d.firstSeen, lastSeen: d.lastSeen)
                sc.count += 1
                sc.sightings += d.count
                sc.firstSeen = min(sc.firstSeen, d.firstSeen)
                sc.lastSeen = max(sc.lastSeen, d.lastSeen)
                shapes[shape] = sc
                continue
            }
            var r = d
            let hash = Self.hash(d.key, key)
            r.key = "\(d.medium.rawValue):h-\(hash)"
            r.address = String(d.address.prefix(8)) + ":…"
            r.name = d.name.map { _ in "h-" + Self.hash("n:" + d.name!, key) }
            r.ssid = d.ssid.map { s in s.isEmpty ? "" : "h-" + Self.hash("s:" + s, key) }
            r.maxLocation = nil
            r.sampleHex = nil
            r.redacted = true
            if let existing = devices[r.key] {
                r.count += existing.count
                r.firstSeen = min(r.firstSeen, existing.firstSeen)
                r.lastSeen = max(r.lastSeen, existing.lastSeen)
                r.maxRSSI = max(r.maxRSSI, existing.maxRSSI)
            }
            devices[r.key] = r
        }
    }

    /// For sharing: unmatched devices lose names, SSIDs, raw data and place; addresses keep only the vendor prefix.
    public func redactedForExport() -> DeviceLog {
        var copy = self
        var n = 0
        for (k, d) in devices where d.signatureIDs.isEmpty {
            var r = d
            r.name = nil; r.ssid = nil; r.sampleHex = nil; r.maxLocation = nil
            copy.devices[k] = nil
            if d.redacted != true {
                // The key holds the full address too ("wifi:AA:BB:…"): replace it, or the cut address means nothing.
                n += 1
                r.address = String(d.address.prefix(8)) + ":…"
                r.key = "\(d.medium.rawValue):x-\(n)"
            }
            copy.devices[r.key] = r
        }
        return copy
    }

    static func hash(_ text: String, _ key: SymmetricKey) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Devices heard within `window` seconds of a time range, strongest first. For the review screen's
    /// "also around at the time" list.
    public func around(_ start: Date, _ end: Date, window: TimeInterval = 30) -> [DeviceSummary] {
        devices.values
            .filter { $0.lastSeen >= start.addingTimeInterval(-window) && $0.firstSeen <= end.addingTimeInterval(window) }
            .sorted { $0.maxRSSI > $1.maxRSSI }
    }
}
