import Foundation

/// One thing the dongle heard, in a form the matcher and the encounter tracker share.
public struct Sighting: Sendable, Equatable, Codable {
    public enum Medium: String, Sendable, Codable { case ble, wifi }

    public var time: Date
    public var medium: Medium
    /// BLE address or WiFi BSSID, "AA:BB:CC:DD:EE:FF".
    public var address: String
    /// BLE address type from the dongle (0 public, 1 random); nil for WiFi.
    public var addressType: Int?
    public var rssi: Int
    public var ssid: String?
    public var channel: Int?
    public var advertisement: BLEAdvertisement?
    public var rawHex: String?

    public init(time: Date, medium: Medium, address: String, addressType: Int? = nil, rssi: Int,
                ssid: String? = nil, channel: Int? = nil, advertisement: BLEAdvertisement? = nil, rawHex: String? = nil) {
        self.time = time; self.medium = medium; self.address = address; self.addressType = addressType
        self.rssi = rssi; self.ssid = ssid; self.channel = channel; self.advertisement = advertisement; self.rawHex = rawHex
    }

    public static func from(_ report: BLEReport, at time: Date) -> Sighting {
        Sighting(time: time, medium: .ble, address: report.address, addressType: report.addressType, rssi: report.rssi,
                 advertisement: BLEAdvertisement.parse(hex: report.dataHex), rawHex: report.dataHex)
    }

    public static func from(_ beacon: WiFiBeacon, at time: Date) -> Sighting {
        Sighting(time: time, medium: .wifi, address: beacon.bssid, rssi: beacon.rssi,
                 ssid: beacon.ssid, channel: beacon.channel)
    }

    /// The key an encounter is grouped by.
    public var emitterKey: String { "\(medium.rawValue):\(address)" }

    /// A short label for logs and the review screen.
    public var label: String {
        if let ssid, !ssid.isEmpty { return ssid }
        if let name = advertisement?.name, !name.isEmpty { return name }
        return address
    }
}

/// Matches sightings against a catalog. Regexes are compiled once.
public final class SignatureMatcher: @unchecked Sendable {
    // @unchecked: everything stored is immutable after init; NSRegularExpression is thread-safe for matching.
    private struct Compiled {
        let signature: Signature
        let match: CompiledRule
        let exclude: CompiledRule?
    }

    private struct CompiledRule {
        let rule: Signature.Rule
        let ssid: NSRegularExpression?
        let name: NSRegularExpression?
        let mfg: NSRegularExpression?
        let prefixes: [String]?
        let services: Set<String>?
        let serviceData: Set<String>?
        let serviceDataASCII: [(uuid: String, re: NSRegularExpression)]?
        let addresses: Set<String>?
    }

    private let compiled: [Compiled]
    public let catalog: SignatureCatalog

    public init(catalog: SignatureCatalog = .bundled()) {
        assert(catalog.problems().isEmpty, "signature catalog problems: \(catalog.problems())")
        self.catalog = catalog
        compiled = catalog.signatures.map { s in
            Compiled(signature: s, match: Self.compile(s.match), exclude: s.exclude.map(Self.compile))
        }
    }

    private static func compile(_ r: Signature.Rule) -> CompiledRule {
        // A pattern that doesn't compile becomes one that never matches (`(?!)`), so a broken rule matches less,
        // never more. `problems()` reports it and the tests fail on it.
        func re(_ p: String?) -> NSRegularExpression? {
            p.map { (try? NSRegularExpression(pattern: $0)) ?? (try! NSRegularExpression(pattern: "(?!)")) }
        }
        return CompiledRule(rule: r, ssid: re(r.ssidRegex), name: re(r.nameRegex), mfg: re(r.mfgASCII),
                            prefixes: r.macPrefix?.map { $0.uppercased() },
                            services: r.serviceUUID.map { Set($0.map { $0.uppercased() }) },
                            serviceData: r.serviceDataUUID.map { Set($0.map { $0.uppercased() }) },
                            serviceDataASCII: r.serviceDataASCII.map { $0.map { ($0.key.uppercased(), re($0.value)!) } },
                            addresses: r.address.map { Set($0.compactMap { MACAddress($0)?.description }) })
    }

    /// Every signature this sighting matches, strongest first.
    public func match(_ s: Sighting) -> [Signature] { evaluate(s).matched }

    /// Matches, plus the ids of signatures whose match held but an exclusion rejected (so the caller can keep that
    /// emitter excluded for the rest of the encounter).
    public func evaluate(_ s: Sighting) -> (matched: [Signature], excluded: Set<String>) {
        let facts = Facts(s)
        var matched: [Signature] = []
        var excluded = Set<String>()
        for c in compiled where Self.holds(c.match, facts, requireAll: true) {
            if let x = c.exclude, Self.holds(x, facts, requireAll: false) { excluded.insert(c.signature.id) } else { matched.append(c.signature) }
        }
        return (matched.sorted { $0.tier > $1.tier }, excluded)
    }

    /// Signatures whose *exclusion* holds for this sighting even if the match doesn't (e.g. a scan response with only
    /// the watch's name). Used to make exclusions stick to an emitter.
    public func exclusions(_ s: Sighting) -> Set<String> {
        let facts = Facts(s)
        return Set(compiled.filter { c in c.exclude.map { Self.holds($0, facts, requireAll: false) } ?? false }.map(\.signature.id))
    }

    /// Pre-computed views of a sighting so each rule check is cheap.
    private struct Facts {
        let s: Sighting
        let addressHex: String?
        let mfgASCII: [UInt16: String]
        let mfgHex: [UInt16: String]
        let serviceDataASCII: [String: String]
        let rawASCII: String
        let addressBytes: [UInt8]

        init(_ s: Sighting) {
            self.s = s
            if let mac = MACAddress(s.address), mac.hasVendorPrefix(bleAddressType: s.medium == .ble ? s.addressType : nil) {
                addressHex = mac.description.replacingOccurrences(of: ":", with: "")
            } else {
                addressHex = nil
            }
            var m: [UInt16: String] = [:]
            for (id, hex) in s.advertisement?.manufacturerData ?? [:] { m[id] = Self.ascii(BLEAdvertisement.bytes(fromHex: hex)) }
            mfgASCII = m
            mfgHex = s.advertisement?.manufacturerData ?? [:]
            var sd: [String: String] = [:]
            for (u, hex) in s.advertisement?.serviceData ?? [:] { sd[u] = Self.ascii(BLEAdvertisement.bytes(fromHex: hex)) }
            serviceDataASCII = sd
            addressBytes = MACAddress(s.address)?.bytes ?? []
            rawASCII = s.rawHex.map { Self.ascii(BLEAdvertisement.bytes(fromHex: $0)) } ?? ""
        }

        static func ascii(_ b: [UInt8]) -> String {
            String(b.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
        }
    }

    /// requireAll: every given field must hold (a match rule). Otherwise any one given field holding is enough
    /// (an exclude rule).
    private static func holds(_ c: CompiledRule, _ f: Facts, requireAll: Bool) -> Bool {
        let r = c.rule
        let s = f.s
        switch r.on {
        case .ble where s.medium != .ble: return false
        case .wifi where s.medium != .wifi: return false
        default: break
        }
        var checks: [Bool] = []
        if let p = c.prefixes { checks.append(f.addressHex.map { a in p.contains { a.hasPrefix($0) } } ?? false) }
        if let set = c.addresses { checks.append(MACAddress(s.address).map { set.contains($0.description) } ?? false) }
        if let re = c.ssid { checks.append(s.ssid.map { test(re, $0) } ?? false) }
        if let re = c.name { checks.append(s.advertisement?.name.map { test(re, $0) } ?? false) }
        if let id = r.companyID { checks.append(s.advertisement?.companyIDs.contains(UInt16(id)) ?? false) }
        if let re = c.mfg {
            let payloads = r.companyID.map { f.mfgASCII[UInt16($0)].map { [$0] } ?? [] } ?? Array(f.mfgASCII.values)
            checks.append(payloads.contains { test(re, $0) })
        }
        if let set = c.services {
            let need = max(1, r.minServiceMatches ?? 1)
            checks.append(set.intersection(s.advertisement?.serviceUUIDs ?? []).count >= need)
        }
        if let pairs = c.serviceDataASCII {
            checks.append(pairs.contains { p in f.serviceDataASCII[p.uuid].map { test(p.re, $0) } ?? false })
        }
        if r.mfgStartsWithAddress == true {
            let a = f.addressBytes
            let starts = f.mfgHex.values.contains { hex in
                let b = Array(BLEAdvertisement.bytes(fromHex: hex).prefix(6))
                return a.count == 6 && b.count == 6 && (b == a || b == Array(a.reversed()))
            }
            checks.append(starts)
        }
        if let set = c.serviceData { checks.append(!(set.isDisjoint(with: s.advertisement?.serviceDataUUIDs ?? []))) }
        if let needles = r.rawASCII { checks.append(needles.contains { f.rawASCII.contains($0) }) }
        if let band = r.band {
            let ch = s.channel ?? 0
            checks.append(band == "5" ? ch > 14 : (ch >= 1 && ch <= 14))
        }
        if checks.isEmpty { return false }
        return requireAll ? checks.allSatisfy { $0 } : checks.contains(true)
    }

    private static func test(_ re: NSRegularExpression, _ text: String) -> Bool {
        re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
