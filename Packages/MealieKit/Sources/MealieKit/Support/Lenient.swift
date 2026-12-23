import Foundation

/// Mealie's JSON differs between versions (snake_case vs camelCase, nulls, numbers as strings), so DTOs
/// decode field by field and never throw for a bad optional value.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Decodes to nil instead of throwing, so one bad element does not fail a whole array.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

typealias Fields = KeyedDecodingContainer<AnyKey>

extension Decoder {
    func fields() throws -> Fields { try container(keyedBy: AnyKey.self) }
}

extension KeyedDecodingContainer where Key == AnyKey {
    func get<T: Decodable>(_ keys: String...) -> T? {
        for key in keys {
            if let value = (try? decodeIfPresent(T.self, forKey: AnyKey(key))) ?? nil { return value }
        }
        return nil
    }

    func list<T: Decodable>(_ keys: String...) -> [T] {
        for key in keys {
            if let items = (try? decodeIfPresent([Lossy<T>].self, forKey: AnyKey(key))) ?? nil { return items.compactMap(\.value) }
        }
        return []
    }

    func string(_ keys: String...) -> String? {
        for key in keys {
            let k = AnyKey(key)
            if let s = (try? decodeIfPresent(String.self, forKey: k)) ?? nil { return s }
            if let d = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil { return d.formatted(.number.grouping(.never)) }
        }
        return nil
    }

    func double(_ keys: String...) -> Double? {
        for key in keys {
            let k = AnyKey(key)
            if let d = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil { return d }
            if let s = (try? decodeIfPresent(String.self, forKey: k)) ?? nil, let d = StepTimerParser.number(from: s) { return d }
        }
        return nil
    }

    func int(_ keys: String...) -> Int? {
        for key in keys {
            let k = AnyKey(key)
            if let i = (try? decodeIfPresent(Int.self, forKey: k)) ?? nil { return i }
            if let d = (try? decodeIfPresent(Double.self, forKey: k)) ?? nil, d.isFinite { return Int(d) }
        }
        return nil
    }

    func bool(_ keys: String...) -> Bool? {
        for key in keys { if let b = (try? decodeIfPresent(Bool.self, forKey: AnyKey(key))) ?? nil { return b } }
        return nil
    }

    func uuid(_ keys: String...) -> UUID? {
        for key in keys { if let s = (try? decodeIfPresent(String.self, forKey: AnyKey(key))) ?? nil, let u = UUID(uuidString: s) { return u } }
        return nil
    }

    func date(_ keys: String...) -> Date? {
        for key in keys { if let s = (try? decodeIfPresent(String.self, forKey: AnyKey(key))) ?? nil, let d = parseServerDate(s) { return d } }
        return nil
    }
}

/// Accepts "2026-12-23", "2026-12-23T10:43:13", with or without fraction (any length) and zone ("Z", "+00:00", "+0100").
/// Values without a zone are UTC, which is what Mealie stores.
func parseServerDate(_ text: String) -> Date? {
    let u = Array(text.utf8)
    var i = 0
    func digits(_ n: Int) -> Int? {
        guard i + n <= u.count else { return nil }
        var v = 0
        for k in 0..<n { let c = u[i + k]; guard c >= 48, c <= 57 else { return nil }; v = v * 10 + Int(c - 48) }
        i += n
        return v
    }
    func skip(_ chars: UInt8...) -> Bool { if i < u.count, chars.contains(u[i]) { i += 1; return true }; return false }
    guard let y = digits(4), skip(45), let mo = digits(2), skip(45), let d = digits(2), (1...12).contains(mo), (1...31).contains(d) else { return nil }
    var h = 0, mi = 0, s = 0, frac = 0.0, offset = 0
    if skip(84, 32) { // T or space
        guard let hh = digits(2), skip(58), let mm = digits(2) else { return nil }
        h = hh; mi = mm
        if skip(58) { guard let ss = digits(2) else { return nil }; s = ss }
        if skip(46, 44) {
            var scale = 0.1
            while i < u.count, u[i] >= 48, u[i] <= 57 { frac += Double(u[i] - 48) * scale; scale /= 10; i += 1 }
        }
        if i < u.count, u[i] == 43 || u[i] == 45 {
            let sign = u[i] == 43 ? 1 : -1
            i += 1
            if let oh = digits(2) { _ = skip(58); offset = sign * (oh * 3600 + (digits(2) ?? 0) * 60) }
        }
    }
    // Days from civil (Howard Hinnant).
    let yy = mo <= 2 ? y - 1 : y
    let era = (yy >= 0 ? yy : yy - 399) / 400
    let yoe = yy - era * 400
    let doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    let days = era * 146_097 + doe - 719_468
    return Date(timeIntervalSince1970: Double(days * 86_400 + h * 3600 + mi * 60 + s - offset) + frac)
}
