import Foundation

struct RetentionPolicy: Equatable {
    /// 0 = unlimited for every field.
    var maxItems: Int
    var maxDays: Int
    var maxImageDays: Int
}

enum Retention {
    /// Applies the policy. Pinned items are always kept.
    /// `items` may be in any order; the result keeps the input order.
    static func prune(_ items: [ClipItem], policy: RetentionPolicy, now: Date = Date()) -> (kept: [ClipItem], removed: [ClipItem]) {
        let day: TimeInterval = 86_400
        var kept: [ClipItem] = []
        var removed: [ClipItem] = []

        for item in items {
            if item.pinned { kept.append(item); continue }
            let age = now.timeIntervalSince(item.updatedAt)
            if policy.maxDays > 0, age > Double(policy.maxDays) * day {
                removed.append(item); continue
            }
            if item.kind == .image, policy.maxImageDays > 0, age > Double(policy.maxImageDays) * day {
                removed.append(item); continue
            }
            kept.append(item)
        }

        if policy.maxItems > 0 {
            let unpinned = kept.filter { !$0.pinned }
            if unpinned.count > policy.maxItems {
                let sorted = unpinned.sorted { $0.updatedAt > $1.updatedAt }
                let drop = Set(sorted.dropFirst(policy.maxItems).map { $0.id })
                removed.append(contentsOf: kept.filter { drop.contains($0.id) })
                kept.removeAll { drop.contains($0.id) }
            }
        }
        return (kept, removed)
    }
}
