import Foundation

// Pure statistics types + aggregation (no AppKit; unit-testable).

enum StatKind: String, Codable, CaseIterable {
    /// The history panel was opened.
    case open
    /// An item was pasted / copied from ClipPaw.
    case paste

    var titleKey: String { "stats.metric." + rawValue }
}

struct StatEvent: Codable, Equatable {
    var date: Date
    var kind: StatKind
    /// Frontmost app (opens) or paste target app (pastes).
    var bundleID: String?
}

struct AppCount: Identifiable, Equatable {
    var bundleID: String
    var count: Int
    var id: String { bundleID }
}

struct DayCount: Identifiable, Equatable {
    var day: Int
    var count: Int
    var id: Int { day }
}

/// A calendar month (year + 1-based month).
struct MonthKey: Equatable {
    var year: Int
    var month: Int

    static func containing(_ date: Date, calendar: Calendar) -> MonthKey {
        let c = calendar.dateComponents([.year, .month], from: date)
        return MonthKey(year: c.year ?? 2000, month: c.month ?? 1)
    }

    func firstDay(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? Date()
    }

    func adding(months n: Int, calendar: Calendar) -> MonthKey {
        let d = calendar.date(byAdding: .month, value: n, to: firstDay(calendar)) ?? firstDay(calendar)
        return MonthKey.containing(d, calendar: calendar)
    }

    func dayCount(_ calendar: Calendar) -> Int {
        calendar.range(of: .day, in: .month, for: firstDay(calendar))?.count ?? 30
    }
}

enum StatsMath {
    static func events(_ events: [StatEvent], kind: StatKind, in month: MonthKey, calendar: Calendar) -> [StatEvent] {
        events.filter { $0.kind == kind && MonthKey.containing($0.date, calendar: calendar) == month }
    }

    /// One entry per day of the month (day 1…n), zero-filled.
    static func dailyCounts(_ all: [StatEvent], kind: StatKind, month: MonthKey, calendar: Calendar) -> [DayCount] {
        var counts = Array(repeating: 0, count: month.dayCount(calendar))
        for e in events(all, kind: kind, in: month, calendar: calendar) {
            let day = calendar.component(.day, from: e.date)
            if day >= 1 && day <= counts.count { counts[day - 1] += 1 }
        }
        return counts.enumerated().map { DayCount(day: $0.offset + 1, count: $0.element) }
    }

    /// Apps ranked by count (ties by bundle id), events without an app are skipped.
    static func topApps(_ all: [StatEvent], kind: StatKind, month: MonthKey, calendar: Calendar, limit: Int = 10) -> [AppCount] {
        var map: [String: Int] = [:]
        for e in events(all, kind: kind, in: month, calendar: calendar) {
            guard let bid = e.bundleID, !bid.isEmpty else { continue }
            map[bid, default: 0] += 1
        }
        return map.map { AppCount(bundleID: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.bundleID < $1.bundleID }
            .prefix(limit)
            .map { $0 }
    }
}
