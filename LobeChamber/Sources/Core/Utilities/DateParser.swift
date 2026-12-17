import Foundation

enum DateParser {
    private static let lock = NSLock()

    private static let fractionalISO: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static let standardISO: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static let fallbackFormatters: [DateFormatter] = {
        let patterns = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss.SSSSSSZZZZZ",
            "yyyy-MM-dd HH:mm:ssZZZZZ",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd",
        ]
        return patterns.map { pattern in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = pattern
            return f
        }
    }()

    private static let httpFormatters: [DateFormatter] = {
        let patterns = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, dd-MMM-yyyy HH:mm:ss zzz",
            "EEE, dd MMM yy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy",
        ]
        return patterns.map { pattern in
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = pattern
            return f
        }
    }()

    static func parse(_ string: String?) -> Date? {
        guard let raw = string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }

        if let date = fractionalISO.date(from: raw) {
            return date
        }
        if let date = standardISO.date(from: raw) {
            return date
        }
        for formatter in fallbackFormatters {
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    static func parseHTTPDate(_ string: String) -> Date? {
        let raw = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        for formatter in httpFormatters {
            if let date = formatter.date(from: raw) {
                return date
            }
        }
        return nil
    }

    static func iso8601String(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractionalISO.string(from: date)
    }

    static func decodeFlexibleDate(from decoder: Decoder) -> Date? {
        guard let container = try? decoder.singleValueContainer() else {
            return nil
        }
        if container.decodeNil() {
            return nil
        }
        if let str = try? container.decode(String.self) {
            if let parsed = parse(str) {
                return parsed
            }
            if let num = Double(str) {
                return dateFromEpoch(num)
            }
            return nil
        }
        if let intVal = try? container.decode(Int64.self) {
            return dateFromEpoch(Double(intVal))
        }
        if let doubleVal = try? container.decode(Double.self), doubleVal.isFinite {
            return dateFromEpoch(doubleVal)
        }
        return nil
    }

    static func date(from value: JSONValue?) -> Date? {
        guard let value else { return nil }
        switch value {
        case .string(let str):
            if let parsed = parse(str) { return parsed }
            if let num = Double(str), num.isFinite { return dateFromEpoch(num) }
            return nil
        case .int(let i):
            return dateFromEpoch(Double(i))
        case .double(let d):
            return d.isFinite ? dateFromEpoch(d) : nil
        default:
            return nil
        }
    }

    private static func dateFromEpoch(_ value: Double) -> Date {
        // Values larger than 10^11 are milliseconds since Unix epoch (e.g. 1795877176080)
        if abs(value) > 100_000_000_000 {
            return Date(timeIntervalSince1970: value / 1000.0)
        }
        return Date(timeIntervalSince1970: value)
    }
}
