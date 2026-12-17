import Foundation

enum Formatters {
    private static let lock = NSLock()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return f
    }()

    static func relativeTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let diff = now.timeIntervalSince(date)
        if diff < 45 {
            return "now"
        }
        let seconds = Int(diff)
        if seconds < 3600 {
            return "\(max(1, seconds / 60))m"
        }
        if seconds < 86_400 {
            return "\(seconds / 3600)h"
        }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now) ?? now) {
            return "Yesterday"
        }
        let days = seconds / 86_400
        if days < 7 {
            return "\(days)d"
        }
        lock.lock()
        defer { lock.unlock() }
        return shortDateFormatter.string(from: date)
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total < 60 {
            return "\(total)s"
        }
        if total < 3600 {
            let mins = total / 60
            let secs = total % 60
            return "\(mins)m \(secs)s"
        }
        let hours = total / 3600
        let mins = (total % 3600) / 60
        return String(format: "%dh %02dm", hours, mins)
    }

    static func duration(ms: Double) -> String {
        guard ms.isFinite, ms >= 0 else { return "0.0s" }
        let seconds = ms / 1000.0
        if seconds < 60 {
            return String(format: "%.1fs", seconds)
        }
        return elapsed(seconds)
    }

    static func compactTokens(_ count: Int) -> String {
        if count < 1000 {
            return "\(count)"
        }
        if count < 1_000_000 {
            return String(format: "%.1fK", Double(count) / 1000.0)
        }
        return String(format: "%.1fM", Double(count) / 1_000_000.0)
    }

    static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
