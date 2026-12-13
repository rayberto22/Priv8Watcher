/// Which WiFi channels each quick scan checks. The dongle takes at most 8 per scan (about 5 s with the gap).
///
/// Police routers: Cradlepoint (NCOS 7.0.50+) puts 5 GHz only on 100–144 and 149–165; Axon's Fleet setup turns
/// 2.4 GHz off. The Axon hubs heard so far sat on 149 and 161, heard once each, so those stay quick. The rest of
/// 5 GHz below 100 and the 2.4 GHz channels between 1, 6 and 11 are mostly homes: about every 5 minutes, as the
/// old full sweep did.
public struct WiFiChannelPlan: Sendable {
    public static let every = [1, 6, 11]
    public static let upper = [149, 157, 161, 153, 165]
    public static let dfs = [100, 104, 108, 112, 116, 120, 124, 128, 132, 136, 140, 144]
    public static let rest = [36, 40, 44, 48, 52, 56, 60, 64, 2, 3, 4, 5, 7, 8, 9, 10]
    /// The dongle's limit ("chs" takes 8; more are dropped).
    public static let perScan = 8

    /// Home-area focus: where the local police gear is known to sit, check it on nearly every scan.
    public static let focus = every + upper
    /// In focus, every 6th scan sweeps the other channels instead, so all of them still come round in about 2 minutes.
    public static let sweepEvery = 6

    /// Set before each scan: inside the home area (Settings → Home area focus).
    public var focused = false

    private var scan = 0
    private var u = 0, d = 0, r = 0
    private var f = 0, fs = 0

    public init() {}

    public mutating func next() -> [Int] {
        if focused { return nextFocused() }
        var chs = Self.every
        for _ in 0..<2 { chs.append(Self.upper[u % Self.upper.count]); u += 1 }
        let restTurn = scan % 4 == 3
        for _ in 0..<(restTurn ? 2 : 3) { chs.append(Self.dfs[d % Self.dfs.count]); d += 1 }
        if restTurn { chs.append(Self.rest[r % Self.rest.count]); r += 1 }
        scan += 1
        return chs
    }

    private mutating func nextFocused() -> [Int] {
        f += 1
        guard f % Self.sweepEvery == 0 else { return Self.focus }
        let others = Self.dfs + Self.rest
        let chs = (0..<Self.perScan).map { others[(fs + $0) % others.count] }
        fs += Self.perScan
        return chs
    }

    /// For the log: how often each group comes round, at about 5 s a scan.
    public static let summary = "WiFi: 1, 6, 11 every scan; 149–165 every ~12 s; 100–144 every ~22 s; the rest every ~5 min"
    public static let focusSummary = "WiFi, home area: 1, 6, 11 and 149–165 on 5 of every 6 scans (~6 s); every other channel about every 2 min"
}
