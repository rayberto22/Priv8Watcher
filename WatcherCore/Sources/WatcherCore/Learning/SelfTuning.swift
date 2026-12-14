import CryptoKit
import Foundation

// Self-tuning: learning new rules from the owner's "Mark police" taps, on the phone, with no one's help.
//
// 1. After a drive, everything heard around each mark (3 minutes before to 1 minute after) is ranked: devices that
//    showed up only then, moved past like a vehicle, and look like fleet or police gear rank first. Devices heard on
//    other drives without a mark (home and shop routers, your own car and phone) are left out.
// 2. One device heard near two marks at different times is that car: Watcher learns its address (Level 1).
//    The owner can also pick one by hand ("Watch for this device").
// 3. One kind of device (same maker and network style, same network-name pattern, same Bluetooth maker code) near
//    3 or more marks in different places (cells that don't touch), and rarely heard otherwise, becomes a rule
//    (Level 2). Learned rules start as "caution", and labels turn them down like any other rule.

/// Something heard around a mark, ranked by how much it looks like a police vehicle that was passing.
public struct MarkCandidate: Sendable, Codable, Equatable, Identifiable {
    public var id: String { key }
    public var key: String
    public var medium: Sighting.Medium
    public var address: String
    public var vendor: String?
    public var ssid: String?
    public var name: String?
    public var channel: Int?
    public var peakRSSI: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var score: Double
    /// Why it ranks where it does, in plain words.
    public var reasons: [String]
    /// The kinds of device it is, for Level 2 (see `SelfTuning.features`).
    public var features: [String]
    /// The address stays the same, so this very device can be recognised again.
    public var publicAddress: Bool

    /// A short line for the screen: "Hidden 5 GHz WiFi · Sierra Wireless".
    public var title: String {
        var parts: [String] = []
        if medium == .wifi {
            if let s = ssid, !s.isEmpty { parts.append("WiFi “\(s)”") } else { parts.append("Hidden WiFi") }
            if let ch = channel { parts[0] += ch > 14 ? " (5 GHz)" : " (2.4 GHz)" }
        } else {
            parts.append(name.map { "Bluetooth “\($0)”" } ?? "Bluetooth device")
        }
        parts.append(vendor ?? "unknown maker")
        return parts.joined(separator: " · ")
    }

    /// Strong enough to count toward learning without the owner picking it.
    public var isStrong: Bool { score >= SelfTuning.strongScore }
}

/// One mark and what was heard around it.
public struct MarkReport: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var time: Date
    public var location: GeoPoint?
    /// Ranked, best first (at most 5).
    public var candidates: [MarkCandidate]
    /// Names of rules that already matched something around the mark (Watcher heard it as police).
    public var alreadyKnown: [String]
}

/// A rule Watcher made from the owner's marks. Kept in `learning.json`, added to the built-in rules when enabled.
public struct LearnedRule: Sendable, Codable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Codable {
        /// One particular device (that car).
        case device
        /// A kind of device.
        case pattern
    }

    public var id: String { signature.id }
    public var kind: Kind
    public var signature: Signature
    public var created: Date
    /// How many marks it was heard near when it was made.
    public var marks: Int
    public var enabled: Bool
    /// Plain words: what it matches and why.
    public var summary: String
    /// Apple Intelligence's wording, when the iPhone has it.
    public var explanation: String?
    /// Why Watcher turned it off by itself, if it did.
    public var disabledReason: String?
    /// The Level 2 feature or device key it came from, so it's never made twice.
    public var source: String
}

/// One analysed mark, kept so marks on later drives can add up.
public struct MarkFinding: Sendable, Codable, Equatable {
    public var markID: UUID
    public var time: Date
    /// Geohash-6 cell (about 1 km), to tell "different places" apart. Nothing finer is kept.
    public var cell: String?
    /// Features of the strong candidates.
    public var features: [String]
    /// Public addresses of the strong candidates (emitter keys).
    public var deviceKeys: [String]
    /// Feature or device key → words for it ("hidden 5 GHz WiFi from Sierra Wireless").
    public var words: [String: String]
    /// The owner wasn't sure it was police: counts half. Optional: older files don't have it.
    public var unsure: Bool?
    public var weight: Double { unsure == true ? 0.5 : 1 }
}

/// What self-tuning remembers between drives.
public struct SelfTuningMemory: Sendable, Codable, Equatable {
    /// Drives counted into the background.
    public var drives = 0
    /// Background: keyed hash of a device → on how many drives it was heard away from any mark.
    public var seenDrives: [String: Int] = [:]
    /// Background: feature → on how many drives a device of that kind was heard away from any mark.
    public var featureDrives: [String: Int] = [:]
    public var findings: [MarkFinding] = []
    /// Drives already analysed (newest 300), so a drive is never counted twice.
    public var analyzed: [UUID] = []
    /// Sources (features or device keys) the owner deleted: never proposed again.
    public var refused: Set<String> = []

    public init() {}
}

public enum SelfTuning {
    /// Around a mark: what was heard from 3 minutes before (people mark late) to 1 minute after.
    public static let before: TimeInterval = 180
    public static let after: TimeInterval = 60
    /// A passing car is heard for a few minutes at most; longer is something travelling with you or fixed.
    public static let maxDuration: TimeInterval = 300
    public static let strongScore = 2.0
    /// Level 2: marks needed, and how rare the kind must be away from marks.
    public static let marksForPattern = 3
    public static let maxBackgroundShare = 0.1
    /// Level 1: the same device near marks at least this far apart in time, in two different places.
    public static let deviceMarksApart: TimeInterval = 10 * 60

    public static func window(_ m: Mark) -> ClosedRange<Date> {
        m.time.addingTimeInterval(-before)...m.time.addingTimeInterval(after)
    }

    // MARK: words

    private static let policeWords = try! NSRegularExpression(
        pattern: #"(?i)(sheriff|police|patrol|trooper|deputy|cruiser|\bk9\b|\bchp\b|\bmdt\b|\bmdc\b|\bunit\b|\bpd\b|[a-z]{1,4}pd\b|\b[a-z]{2,4}so\b|\bso[-_ ]?\d)"#)
    private static let consumerWords = try! NSRegularExpression(
        pattern: #"(?i)(xfinity|^att|verizon|netgear|tp-?link|linksys|asus|spectrum|frontier|centurylink|starlink|t-?mobile|optimum|\bcox\b|home|house|family|famil|guest|iphone|galaxy|pixel|android|^direct-|printer|laserjet|roku|\btv\b|chromecast|blink|wyze|\bring\b|tesla|mychevrolet|mygmc|mazda|toyota|honda|subaru|hyundai|\bkia\b|audi|bmw|mercedes|^car-|smartphone|mifi|jetpack|hotspot|\bfbi\b)"#)
    /// Short code plus number, like "U110", "MDT-12", "1234-5g". Not "Spin 2020" or "North52" (homes).
    private static let unitLike = try! NSRegularExpression(
        pattern: #"(?i)^([a-z]{1,3}[-_ ]?)?\d{2,5}([-_ ]?(5g|2g|2\.4g))?$"#)
    /// Makers of home WiFi: their networks around a mark are almost always houses.
    private static let homeRouterMakers = try! NSRegularExpression(
        pattern: #"(?i)(eero|arris|netgear|tp-?link|sagemcom|technicolor|linksys|asus|askey|actiontec|commscope|hitron|calix|google|amazon|belkin|d-link|zyxel|humax|vantiva|sercomm|nokia shanghai|plume|starlink|space exploration)"#)

    /// Bluetooth maker codes on almost every phone, watch and earbud: never evidence of anything.
    static let commonCompanies: Set<UInt16> = [0x004C, 0x0006, 0x00E0, 0x0075, 0x0087, 0x038F, 0x0171, 0x012D, 0x009E,
                                              0x0059, 0x02E5, 0x0157, 0x0310, 0x0822]

    private static func test(_ re: NSRegularExpression, _ s: String?) -> Bool {
        guard let s, !s.isEmpty else { return false }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// The 6-hex-digit vendor prefix of a device with a real (not random) address, if any.
    static func oui(_ d: DeviceSummary) -> String? {
        let hex = d.address.prefix(8).replacingOccurrences(of: ":", with: "").uppercased()
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let first = UInt8(hex.prefix(2), radix: 16) else { return nil }
        if first & 0x02 != 0 { return nil }                       // locally administered: phones, hotspots
        if d.medium == .ble && d.addressType == 1 { return nil }  // random Bluetooth address
        return hex
    }

    /// Not a random Bluetooth address and not a locally administered one (works on trimmed devices too).
    static func hasStableAddress(_ d: DeviceSummary) -> Bool {
        if d.medium == .ble && d.addressType == 1 { return false }
        guard let first = UInt8(d.address.prefix(2), radix: 16) else { return false }
        return first & 0x02 == 0
    }

    static func isPublic(_ d: DeviceSummary) -> Bool {
        guard d.redacted != true, let mac = MACAddress(d.address) else { return false }
        if d.medium == .ble { return d.addressType == 0 }
        return !mac.isLocallyAdministered
    }

    /// A network name with its numbers made general: "1234-5g" → `(?i)^\d+-5g$`. Nil when it has no number.
    public static func ssidShape(_ ssid: String) -> String? {
        guard ssid.count <= 32 else { return nil }
        // A band suffix ("-5g", "_2.4G") stays as it is: it's part of the style, not a car number.
        var body = Substring(ssid), suffix = ""
        if let r = ssid.range(of: #"[-_ ]?(5g|2g|2\.4g)$"#, options: [.regularExpression, .caseInsensitive]) {
            body = ssid[..<r.lowerBound]
            suffix = NSRegularExpression.escapedPattern(for: String(ssid[r]))
        }
        guard body.contains(where: \.isNumber) else { return nil }
        var out = "", digits = false
        for ch in body {
            if ch.isASCII && ch.isNumber {
                if !digits { out += #"\d+"#; digits = true }
            } else {
                digits = false
                out += NSRegularExpression.escapedPattern(for: String(ch))
            }
        }
        return "(?i)^" + out + suffix + "$"
    }

    /// The kinds of device this is, most general first. Only things a rule can match and a random address can't fake.
    public static func features(of d: DeviceSummary) -> [String] {
        var out: [String] = []
        if d.medium == .wifi {
            if let o = oui(d) {
                let hidden = d.ssid == ""
                let five = (d.channel ?? 0) > 14
                out.append("wifi-oui:\(o)")
                if hidden { out.append("wifi-oui:\(o)|hidden") }
                if five { out.append("wifi-oui:\(o)|5") }
                if hidden && five { out.append("wifi-oui:\(o)|hidden|5") }
            }
            if d.redacted != true, let s = d.ssid, !s.isEmpty, !test(consumerWords, s), let shape = ssidShape(s) {
                out.append("ssid:\(shape)")
            }
        } else {
            if let o = oui(d) { out.append("ble-oui:\(o)") }
            for c in d.companyIDs where !commonCompanies.contains(c) { out.append(String(format: "ble-co:%04X", c)) }
        }
        return out
    }

    // MARK: ranking what was heard around a mark

    public static func report(for mark: Mark, devices: DeviceLog, memory: SelfTuningMemory, fleetPrefixes: Set<String>,
                              catalog: SignatureCatalog, key: SymmetricKey) -> MarkReport {
        let w = window(mark)
        var known = Set<String>()
        var out: [MarkCandidate] = []
        for d in devices.devices.values where d.lastSeen >= w.lowerBound && d.firstSeen <= w.upperBound {
            if !d.signatureIDs.isEmpty {
                for id in d.signatureIDs { if let s = catalog.signature(id) { known.insert(s.name) } }
                continue
            }
            guard d.redacted != true else { continue }
            let duration = d.lastSeen.timeIntervalSince(d.firstSeen)
            guard duration <= maxDuration else { continue }
            let feats = features(of: d)
            let pub = isPublic(d)
            // Random-address Bluetooth with nothing but phone-maker codes: a phone, watch or earbud.
            if d.medium == .ble && !pub && feats.isEmpty { continue }
            var score = 0.0
            var why: [String] = []
            let seen = memory.seenDrives[backgroundKey(d, key: key)] ?? 0
            if seen >= 2 { continue }
            if seen == 1 { score -= 1.5; why.append("Also heard on another drive") }
            if let o = oui(d), fleetPrefixes.contains(o) { score += 3; why.append("Maker of fleet or police gear") }
            let text = d.ssid ?? d.name
            if test(policeWords, text) { score += 3; why.append("Name sounds like police") }
            if d.medium == .wifi, let s = d.ssid {
                if s.isEmpty { score += 1; why.append("Hidden network") }
                else if test(unitLike, s) && !test(consumerWords, s) { score += 2; why.append("Named like a unit number") }
            }
            if test(consumerWords, text) { score -= 2; why.append("Name sounds like a home, phone or car hotspot") }
            if test(homeRouterMakers, d.vendor) { score -= 1.5; why.append("Maker of home WiFi") }
            if (d.channel ?? 0) > 14 { score += 0.5 }
            if d.medium == .wifi && !pub && !test(policeWords, text) { score -= 1; why.append("Changing address (often a phone)") }
            if d.medium == .ble && !d.companyIDs.isEmpty && d.companyIDs.allSatisfy({ commonCompanies.contains($0) }) { score -= 1 }
            score += Double(max(0, min(30, d.maxRSSI + 90))) / 20
            if duration < 60 { score += 0.3; why.append("Heard only briefly, like a car passing") }
            out.append(MarkCandidate(key: d.key, medium: d.medium, address: d.address, vendor: d.vendor, ssid: d.ssid,
                                     name: d.name, channel: d.channel, peakRSSI: d.maxRSSI, firstSeen: d.firstSeen,
                                     lastSeen: d.lastSeen, score: score, reasons: why, features: feats, publicAddress: pub))
        }
        let ranked = out.filter { $0.score > 0.5 }.sorted { $0.score > $1.score }
        return MarkReport(id: mark.id, time: mark.time, location: mark.location, candidates: Array(ranked.prefix(5)),
                          alreadyKnown: known.sorted())
    }

    /// The same keyed hash the privacy trim gives a device, so a device is recognised across drives without its address.
    public static func backgroundKey(_ d: DeviceSummary, key: SymmetricKey) -> String {
        d.redacted == true ? d.key : "\(d.medium.rawValue):h-\(DeviceLog.hash(d.key, key))"
    }

    /// Vendor prefixes of every built-in rule for vehicle, police, router and radio gear.
    public static func fleetPrefixes(_ catalog: SignatureCatalog) -> Set<String> {
        var out = Set<String>()
        for s in catalog.signatures where s.category != .camera {
            for p in s.match.macPrefix ?? [] where p.count >= 6 { out.insert(String(p.prefix(6)).uppercased()) }
        }
        return out
    }

    // MARK: after a drive

    /// Counts the drive into the background and keeps a finding per mark. Returns false if it was already counted.
    @discardableResult
    public static func record(drive id: UUID, marks: [Mark], reports: [MarkReport], devices: DeviceLog,
                              memory: inout SelfTuningMemory, key: SymmetricKey) -> Bool {
        guard !memory.analyzed.contains(id) else { return false }
        memory.analyzed.append(id)
        if memory.analyzed.count > 300 { memory.analyzed.removeFirst(memory.analyzed.count - 300) }
        let windows = marks.map(window)
        var seenKeys = Set<String>(), seenFeatures = Set<String>()
        for d in devices.devices.values where d.signatureIDs.isEmpty {
            if windows.contains(where: { $0.overlaps(d.firstSeen...d.lastSeen) }) { continue }
            // Only addresses that stay the same: a phone's rotating address never comes back, so remembering it is waste.
            if hasStableAddress(d) { seenKeys.insert(backgroundKey(d, key: key)) }
            seenFeatures.formUnion(features(of: d))
        }
        memory.drives += 1
        for k in seenKeys { memory.seenDrives[k, default: 0] += 1 }
        for f in seenFeatures { memory.featureDrives[f, default: 0] += 1 }
        if memory.seenDrives.count > 80_000 { memory.seenDrives = memory.seenDrives.filter { $0.value > 1 } }
        for r in reports {
            let strong = r.candidates.filter(\.isStrong)
            var words: [String: String] = [:]
            for c in strong {
                for f in c.features { words[f] = words[f] ?? describe(feature: f, vendor: c.vendor) }
                if c.publicAddress { words[c.key] = c.title }
            }
            let cell = r.location.map { Geohash.encode(latitude: $0.latitude, longitude: $0.longitude, precision: 6) }
            let unsure = marks.first { $0.id == r.id }?.isUnsure == true
            memory.findings.append(MarkFinding(markID: r.id, time: r.time, cell: cell,
                                               features: Array(Set(strong.flatMap(\.features))).sorted(),
                                               deviceKeys: strong.filter(\.publicAddress).map(\.key), words: words,
                                               unsure: unsure ? true : nil))
        }
        if memory.findings.count > 500 { memory.findings.removeFirst(memory.findings.count - 500) }
        return true
    }

    /// The owner changed a mark to "Not sure" or back, after the drive was analysed.
    public static func setUnsure(_ unsure: Bool, mark id: UUID, memory: inout SelfTuningMemory) {
        for i in memory.findings.indices where memory.findings[i].markID == id { memory.findings[i].unsure = unsure ? true : nil }
    }

    /// Every learned rule needs at least one mark you were sure of; a "Not sure" mark counts half.
    /// Marks in at least two places that don't touch, about 1 km apart or more. A station, and the library or
    /// school next to it, stays put however often it is marked; police cars don't.
    static func inSeparatePlaces(_ fs: [MarkFinding]) -> Bool {
        let cells = Array(Set(fs.compactMap(\.cell))).sorted()
        for (i, a) in cells.enumerated() {
            for b in cells[(i + 1)...] where !Geohash.touching(a, b) { return true }
        }
        return false
    }

    static func enough(_ fs: [MarkFinding], weight needed: Double) -> Bool {
        fs.contains { $0.unsure != true } && fs.map(\.weight).reduce(0, +) >= needed
    }

    /// New rules the marks so far support, not made before and not refused.
    public static func propose(memory: SelfTuningMemory, existing: [LearnedRule], catalog: SignatureCatalog, at now: Date) -> [LearnedRule] {
        let have = Set(existing.map(\.source)).union(memory.refused)
        var out: [LearnedRule] = []

        // Level 1: one device near marks at different times.
        var byDevice: [String: [MarkFinding]] = [:]
        for f in memory.findings { for k in f.deviceKeys { byDevice[k, default: []].append(f) } }
        for (k, fs) in byDevice.sorted(by: { $0.key < $1.key }) where !have.contains(k) {
            // Two marks, one of them sure (a sure one and a not-sure one is 1.5).
            guard enough(fs, weight: 1.5) else { continue }
            let times = fs.map(\.time).sorted()
            guard let first = times.first, let last = times.last, last.timeIntervalSince(first) >= deviceMarksApart else { continue }
            // In two places: a router next to a spot you mark twice (a station) stays put; a car doesn't.
            guard inSeparatePlaces(fs) || fs.contains(where: { $0.cell == nil }) else { continue }
            if let r = deviceRule(key: k, title: fs.compactMap { $0.words[k] }.first, marks: fs.count, at: now) { out.append(r) }
        }

        // Level 2: one kind of device near 3+ marks in different places, rare otherwise. Different days at one
        // place isn't enough: marks at a station on three days would teach the brand of the building's WiFi.
        var byFeature: [String: [MarkFinding]] = [:]
        for f in memory.findings { for x in f.features { byFeature[x, default: []].append(f) } }
        var passing: [(feature: String, hits: Int, words: String?)] = []
        for (x, fs) in byFeature {
            guard enough(fs, weight: Double(marksForPattern)), !have.contains(x) else { continue }
            guard inSeparatePlaces(fs) else { continue }
            let background = Double(memory.featureDrives[x] ?? 0)
            guard background <= max(1, Double(memory.drives) * maxBackgroundShare) else { continue }
            passing.append((x, fs.count, fs.compactMap { $0.words[x] }.first))
        }
        // The most specific kind wins: "hidden 5 GHz from Sierra" over "anything from Sierra" when both pass.
        passing.sort { ($0.feature.split(separator: "|").count, $0.hits) > ($1.feature.split(separator: "|").count, $1.hits) }
        var takenBases = Set<String>()
        for p in passing {
            let base = String(p.feature.split(separator: "|").first ?? "")
            if takenBases.contains(base) { continue }
            guard let r = patternRule(feature: p.feature, words: p.words, marks: p.hits, at: now), catalog.signature(r.id) == nil else { continue }
            takenBases.insert(base)
            out.append(r)
        }
        return out
    }

    /// Learned rules that labels showed to be wrong: off, with the reason.
    public static func turnDown(_ rules: inout [LearnedRule], learning: LearningState) -> [LearnedRule] {
        var changed: [LearnedRule] = []
        for i in rules.indices where rules[i].enabled {
            let c = learning.signatureCounts[rules[i].id] ?? .init()
            if c.falseAlarm >= 2 && c.falseAlarm > c.confirmed * 2 {
                rules[i].enabled = false
                rules[i].disabledReason = "Turned off by itself: marked “Not police” \(Int(c.falseAlarm)) times"
                changed.append(rules[i])
            }
        }
        return changed
    }

    // MARK: making rules

    public static func deviceRule(for c: MarkCandidate, at now: Date) -> LearnedRule? {
        guard c.publicAddress else { return nil }
        return deviceRule(key: c.key, title: c.title, marks: 1, at: now)
    }

    static func deviceRule(key: String, title: String?, marks: Int, at now: Date) -> LearnedRule? {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let medium = Sighting.Medium(rawValue: parts[0]), let mac = MACAddress(parts[1]) else { return nil }
        var rule = Signature.Rule()
        rule.on = medium == .wifi ? .wifi : .ble
        rule.address = [mac.description]
        let id = "learned-device-" + mac.description.replacingOccurrences(of: ":", with: "").lowercased()
        let words = title ?? "\(medium == .wifi ? "WiFi" : "Bluetooth") device \(mac.description)"
        let sig = Signature(id: id, name: "Learned: the car you marked", category: .vehicle, tier: marks >= 2 ? 4 : 3,
                            alertAlone: true,
                            why: "\(words). Heard near \(marks) of your police marks.", match: rule, exclude: nil)
        return LearnedRule(kind: .device, signature: sig, created: now, marks: marks, enabled: true,
                           summary: "This exact device: \(words). It was near \(marks == 1 ? "a police car you marked" : "\(marks) of your police marks").",
                           explanation: nil, disabledReason: nil, source: key)
    }

    static func patternRule(feature: String, words: String?, marks: Int, at now: Date) -> LearnedRule? {
        var rule = Signature.Rule()
        let parts = feature.split(separator: "|").map(String.init)
        guard let head = parts.first else { return nil }
        if head.hasPrefix("wifi-oui:") {
            rule.on = .wifi
            rule.macPrefix = [String(head.dropFirst("wifi-oui:".count))]
            if parts.contains("hidden") { rule.ssidRegex = "^$" }
            if parts.contains("5") { rule.band = "5" }
        } else if head.hasPrefix("ble-oui:") {
            rule.on = .ble
            rule.macPrefix = [String(head.dropFirst("ble-oui:".count))]
        } else if head.hasPrefix("ble-co:") {
            rule.on = .ble
            rule.companyID = Int(head.dropFirst("ble-co:".count), radix: 16)
            if rule.companyID == nil { return nil }
        } else if head.hasPrefix("ssid:") {
            rule.on = .wifi
            rule.ssidRegex = String(feature.dropFirst("ssid:".count))
        } else {
            return nil
        }
        let text = words ?? describe(feature: feature, vendor: nil)
        let id = "learned-" + SHA256.hash(data: Data(feature.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined()
        let sig = Signature(id: id, name: "Learned: \(text)", category: .vehicle, tier: 3, alertAlone: true,
                            why: "Learned from \(marks) of your police marks: \(text) was heard near them and rarely anywhere else.",
                            match: rule, exclude: nil)
        return LearnedRule(kind: .pattern, signature: sig, created: now, marks: marks, enabled: true,
                           summary: "Any \(text). Heard near \(marks) of your police marks, on different days or in different places, and rarely on your other drives.",
                           explanation: nil, disabledReason: nil, source: feature)
    }

    /// Words for a feature: "hidden 5 GHz WiFi from Sierra Wireless".
    public static func describe(feature: String, vendor: String?) -> String {
        let parts = feature.split(separator: "|").map(String.init)
        guard let head = parts.first else { return feature }
        let maker = vendor.map { " from \($0)" } ?? ""
        if head.hasPrefix("wifi-oui:") {
            var kind = "WiFi"
            if parts.contains("5") { kind = "5 GHz " + kind }
            if parts.contains("hidden") { kind = "hidden " + kind }
            return kind + (maker.isEmpty ? " from maker \(head.dropFirst(9))" : maker)
        }
        if head.hasPrefix("ble-oui:") { return "Bluetooth device" + (maker.isEmpty ? " from maker \(head.dropFirst(8))" : maker) }
        if head.hasPrefix("ble-co:") { return "Bluetooth device with maker code 0x\(head.dropFirst(7))" }
        if head.hasPrefix("ssid:") {
            let example = String(feature.dropFirst(5)).replacingOccurrences(of: "(?i)^", with: "")
                .replacingOccurrences(of: "$", with: "").replacingOccurrences(of: #"\d+"#, with: "123")
                .replacingOccurrences(of: "\\", with: "")
            return "WiFi named like “\(example)”"
        }
        return feature
    }

    /// The rule as a `signatures.json` entry, to share (no places, times or other devices in it).
    public static func shareText(_ r: LearnedRule) -> String {
        var s = r.signature
        if r.kind == .device { s.id = s.id.replacingOccurrences(of: "learned-device-", with: "community-device-") }
        else { s.id = s.id.replacingOccurrences(of: "learned-", with: "community-") }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let json = (try? enc.encode(s)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return """
        A detection rule Watcher learned from police sightings (add it to WatcherCore/Sources/WatcherCore/Resources/signatures.json):

        \(json)
        """
    }
}
