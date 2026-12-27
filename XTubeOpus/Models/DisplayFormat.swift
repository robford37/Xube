import Foundation

enum DisplayFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// "5m ago", then a date once "days ago" stops being useful.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<60: return "Just now"
        case ..<3600: return "\(Int(seconds / 60))m ago"
        case ..<86_400: return "\(Int(seconds / 3600))h ago"
        case ..<(7 * 86_400): return "\(Int(seconds / 86_400))d ago"
        default:
            let isThisYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
            return date.formatted(isThisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        }
    }

    /// "Updated just now", "Updated 5m ago", or "Updated Dec 27".
    static func updated(_ date: Date, now: Date = Date()) -> String {
        let label = relative(date, now: now)
        if label == "Just now" { return "Updated just now" }
        return "Updated \(label)"
    }

    static func count(_ value: Int) -> String {
        func short(_ divisor: Double, _ suffix: String) -> String {
            let scaled = (Double(value) / divisor * 10).rounded(.down) / 10
            return (scaled >= 100 || scaled == scaled.rounded() ? String(Int(scaled)) : String(scaled)) + suffix
        }
        switch value {
        case ..<1_000: return "\(value)"
        case ..<1_000_000: return short(1_000, "K")
        case ..<1_000_000_000: return short(1_000_000, "M")
        default: return short(1_000_000_000, "B")
        }
    }
}
