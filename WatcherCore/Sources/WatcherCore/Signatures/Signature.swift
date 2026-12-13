import Foundation

/// What kind of thing a signature points at. Drives the wording of alerts and the combo rules.
public enum SignatureCategory: String, Sendable, Codable, CaseIterable {
    /// Gear mounted in a patrol car (Axon Signal Vehicle, Fleet hub…). Strongest "police car" evidence.
    case vehicle
    /// Body-worn camera: an officer is close, maybe on foot.
    case bodyCam
    /// Axon gear of unknown kind.
    case axon
    /// Other police video makers (WatchGuard, Digital Ally, BodyWorn…).
    case policeVideo
    /// Fleet routers (Cradlepoint, Sierra): context only, many non-police users.
    case router
    /// Two-way radio makers: context only.
    case radio
    /// Fixed cameras and sensors (Flock, ShotSpotter): not a car, but worth knowing.
    case camera

    /// Counts toward the "police vehicle" combo when two of these show up together.
    public var isPoliceClass: Bool {
        switch self {
        case .vehicle, .bodyCam, .axon, .policeVideo: return true
        case .router, .radio, .camera: return false
        }
    }

    public var isFixed: Bool { self == .camera }

    public var spoken: String {
        switch self {
        case .vehicle: return "police vehicle equipment"
        case .bodyCam: return "body camera"
        case .axon: return "Axon device"
        case .policeVideo: return "police video equipment"
        case .router: return "fleet router"
        case .radio: return "radio equipment"
        case .camera: return "surveillance camera"
        }
    }
}

public enum SignatureMedium: String, Sendable, Codable { case ble, wifi, any }

/// One rule from `signatures.json`. Every field given in `match` must hold (AND); any field in
/// `exclude` that holds rejects the sighting.
public struct Signature: Sendable, Codable, Identifiable, Equatable {
    public struct Rule: Sendable, Codable, Equatable {
        public var on: SignatureMedium = .any
        /// Hex prefixes without colons, 6–9 nibbles (OUI, MA-M, MA-S). Only for addresses with a vendor prefix.
        public var macPrefix: [String]?
        public var ssidRegex: String?
        public var nameRegex: String?
        public var companyID: Int?
        /// Regex over the manufacturer payload (after the company ID) shown as ASCII, non-printables as ".".
        public var mfgASCII: String?
        public var serviceUUID: [String]?
        public var serviceDataUUID: [String]?
        /// Any of these strings inside the raw advertisement shown as ASCII.
        public var rawASCII: [String]?
        /// "5" or "2.4" (WiFi only).
        public var band: String?
        /// Service-data UUID → regex over its payload shown as ASCII (non-printables as ".").
        public var serviceDataASCII: [String: String]?
        /// True when the manufacturer payload begins with the device's own address (IDO smartwatches do this).
        public var mfgStartsWithAddress: Bool?
        /// With `serviceUUID`: how many of the listed UUIDs must be present (default 1).
        public var minServiceMatches: Int?
        /// Exact addresses ("AA:BB:CC:DD:EE:FF"): one particular device. Rules learned from your marks use it.
        public var address: [String]?

        public init() {}

        enum CodingKeys: String, CodingKey, CaseIterable {
            case on, macPrefix, ssidRegex, nameRegex, companyID, mfgASCII, serviceUUID, serviceDataUUID, rawASCII, band
            case serviceDataASCII, mfgStartsWithAddress, minServiceMatches, address
        }

        private struct AnyKey: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        public init(from decoder: Decoder) throws {
            // A misspelt key would silently widen a rule: refuse it.
            let all = try decoder.container(keyedBy: AnyKey.self)
            let known = Set(CodingKeys.allCases.map(\.stringValue))
            if let bad = all.allKeys.first(where: { !known.contains($0.stringValue) }) {
                throw DecodingError.dataCorruptedError(forKey: bad, in: all, debugDescription: "Unknown rule key \(bad.stringValue)")
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            on = try c.decodeIfPresent(SignatureMedium.self, forKey: .on) ?? .any
            macPrefix = try c.decodeIfPresent([String].self, forKey: .macPrefix)
            ssidRegex = try c.decodeIfPresent(String.self, forKey: .ssidRegex)
            nameRegex = try c.decodeIfPresent(String.self, forKey: .nameRegex)
            companyID = try c.decodeIfPresent(Int.self, forKey: .companyID)
            mfgASCII = try c.decodeIfPresent(String.self, forKey: .mfgASCII)
            serviceUUID = try c.decodeIfPresent([String].self, forKey: .serviceUUID)
            serviceDataUUID = try c.decodeIfPresent([String].self, forKey: .serviceDataUUID)
            rawASCII = try c.decodeIfPresent([String].self, forKey: .rawASCII)
            band = try c.decodeIfPresent(String.self, forKey: .band)
            serviceDataASCII = try c.decodeIfPresent([String: String].self, forKey: .serviceDataASCII)
            mfgStartsWithAddress = try c.decodeIfPresent(Bool.self, forKey: .mfgStartsWithAddress)
            minServiceMatches = try c.decodeIfPresent(Int.self, forKey: .minServiceMatches)
            address = try c.decodeIfPresent([String].self, forKey: .address)
        }

        /// The regex patterns in this rule, for validation.
        var patterns: [String] {
            [ssidRegex, nameRegex, mfgASCII].compactMap { $0 } + (serviceDataASCII.map { Array($0.values) } ?? [])
        }

        /// How many conditions besides `on` the rule has.
        var conditionCount: Int {
            [macPrefix != nil, ssidRegex != nil, nameRegex != nil, companyID != nil, mfgASCII != nil, serviceUUID != nil,
             serviceDataUUID != nil, rawASCII != nil, band != nil, serviceDataASCII != nil, mfgStartsWithAddress != nil,
             address != nil]
                .filter { $0 }.count
        }
    }

    public var id: String
    public var name: String
    public var category: SignatureCategory
    /// 1 (weak context) … 4 (strong, police-only).
    public var tier: Int
    /// False: only counts as supporting evidence for a combo; never alerts by itself.
    public var alertAlone: Bool
    public var why: String
    public var match: Rule
    public var exclude: Rule?
}

public struct SignatureCatalog: Sendable, Codable {
    public var version: Int
    public var updated: String?
    public var signatures: [Signature]

    public init(version: Int, updated: String?, signatures: [Signature]) {
        self.version = version; self.updated = updated; self.signatures = signatures
    }

    /// Problems that would make a rule match more than intended. Empty when the catalog is sound.
    public func problems() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for s in signatures {
            if !seen.insert(s.id).inserted { out.append("\(s.id): duplicate id") }
            if s.match.conditionCount == 0 { out.append("\(s.id): match has no condition") }
            if (1...4).contains(s.tier) == false { out.append("\(s.id): tier out of range") }
            for p in s.match.patterns + (s.exclude?.patterns ?? []) where (try? NSRegularExpression(pattern: p)) == nil {
                out.append("\(s.id): bad regex \(p)")
            }
            for p in (s.match.macPrefix ?? []) + (s.exclude?.macPrefix ?? []) where !((6...9).contains(p.count) && p.allSatisfy(\.isHexDigit)) {
                out.append("\(s.id): bad prefix \(p)")
            }
            for a in (s.match.address ?? []) + (s.exclude?.address ?? []) where MACAddress(a) == nil {
                out.append("\(s.id): bad address \(a)")
            }
        }
        return out
    }

    public static func bundled() -> SignatureCatalog {
        guard let url = Bundle.module.url(forResource: "signatures", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(SignatureCatalog.self, from: data) else {
            assertionFailure("signatures.json failed to load (unknown key or bad JSON)")
            return SignatureCatalog(version: 0, updated: nil, signatures: [])
        }
        return catalog
    }

    public func signature(_ id: String) -> Signature? { signatures.first { $0.id == id } }
}
