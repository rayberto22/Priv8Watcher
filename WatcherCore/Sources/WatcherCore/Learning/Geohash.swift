import Foundation

/// Standard geohash, used for "known spot" lockouts. Precision 7 is a cell of about 150 × 150 m.
public enum Geohash {
    private static let alphabet = Array("0123456789bcdefghjkmnpqrstuvwxyz")

    public static func encode(latitude: Double, longitude: Double, precision: Int = 7) -> String {
        var lat = (-90.0, 90.0), lon = (-180.0, 180.0)
        var out = ""
        var bit = 0, ch = 0, even = true
        while out.count < precision {
            if even {
                let mid = (lon.0 + lon.1) / 2
                if longitude >= mid { ch |= 1 << (4 - bit); lon.0 = mid } else { lon.1 = mid }
            } else {
                let mid = (lat.0 + lat.1) / 2
                if latitude >= mid { ch |= 1 << (4 - bit); lat.0 = mid } else { lat.1 = mid }
            }
            even.toggle()
            if bit < 4 { bit += 1 } else { out.append(alphabet[ch]); bit = 0; ch = 0 }
        }
        return out
    }

    /// The centre of a cell, or nil for a string that isn't a geohash.
    public static func centre(of cell: String) -> (latitude: Double, longitude: Double)? {
        var lat = (-90.0, 90.0), lon = (-180.0, 180.0)
        var even = true
        for c in cell {
            guard let v = alphabet.firstIndex(of: c) else { return nil }
            for b in (0..<5).reversed() {
                let on = (v >> b) & 1 == 1
                if even {
                    let mid = (lon.0 + lon.1) / 2
                    if on { lon.0 = mid } else { lon.1 = mid }
                } else {
                    let mid = (lat.0 + lat.1) / 2
                    if on { lat.0 = mid } else { lat.1 = mid }
                }
                even.toggle()
            }
        }
        return ((lat.0 + lat.1) / 2, (lon.0 + lon.1) / 2)
    }

    /// Whether two cells of the same size are the same cell or touch (sides or corners).
    public static func touching(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count == b.count, let c = centre(of: a) else { return false }
        return neighbourhood(latitude: c.latitude, longitude: c.longitude, precision: a.count).contains(b)
    }

    /// The cell for a point plus its 8 neighbours, so a lockout doesn't end at an arbitrary cell edge.
    public static func neighbourhood(latitude: Double, longitude: Double, precision: Int = 7) -> [String] {
        // Cell size at this precision: 35 bits → lat 17 bits, lon 18 bits for precision 7.
        let bits = precision * 5
        let latBits = bits / 2, lonBits = bits - latBits
        let dLat = 180.0 / pow(2, Double(latBits)), dLon = 360.0 / pow(2, Double(lonBits))
        var cells: [String] = []
        for i in -1...1 {
            for j in -1...1 {
                let c = encode(latitude: max(-89.999, min(89.999, latitude + Double(i) * dLat)),
                               longitude: longitude + Double(j) * dLon, precision: precision)
                if !cells.contains(c) { cells.append(c) }
            }
        }
        return cells
    }
}
