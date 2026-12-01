import Foundation
import SwiftData

struct WorkoutComparison {
    struct Entry: Identifiable {
        let session: ComparisonSession
        let day: Date
        let score: ComparisonScore?
        let earlier: Bool
        var id: PersistentIdentifier { session.id }
    }

    struct Day: Identifiable {
        let date: Date
        let entries: [Entry]
        var id: Date { date }
    }

    struct Benchmark {
        let leader: Entry
        let score: ComparisonScore
        let tieCount: Int
        let onlyPriorOfSource: Bool
        let difference: String?
    }

    let selected: ComparisonSession
    let selectedScore: ComparisonScore?
    let days: [Day]
    let last: [Entry]
    let best: [Entry]
    let bestEstimate: [Entry]
    let chart: [Entry]
    let earlierCount: Int
    let hasUnorderedPeers: Bool
    let benchmark: Benchmark?

    init?(selectedID: PersistentIdentifier, history: [ComparisonSession]) {
        let anchors = history.filter { $0.id == selectedID }
        guard anchors.count == 1, let anchor = anchors.first else { return nil }
        selected = anchor
        selectedScore = ComparisonScore.result(for: anchor.pieces)
        let entries = history.compactMap { session -> Entry? in
            guard session.id != selectedID, let day = session.day, session.plan == anchor.plan else { return nil }
            let earlier = session.isEarlier(than: anchor)
            // Include unordered peers on the selected date as context. A later
            // result must never enter a historical workout's benchmark.
            guard earlier || (session.day == anchor.day && !anchor.isEarlier(than: session)) else { return nil }
            return Entry(session: session, day: day, score: ComparisonScore.result(for: session.pieces), earlier: earlier)
        }
        let groups = Dictionary(grouping: entries, by: \.day)
        hasUnorderedPeers = entries.contains { !$0.earlier }
        days = groups.keys.sorted(by: >).map { date in
            let rows = groups[date, default: []]
            let timesKnown = rows.allSatisfy { $0.session.time != nil }
            return Day(date: date, entries: rows.sorted { left, right in
                if timesKnown, let a = left.session.time, let b = right.session.time, a != b { return a > b }
                if left.session.title != right.session.title { return left.session.title < right.session.title }
                return left.id < right.id
            })
        }
        let earlier = days.flatMap(\.entries).filter(\.earlier)
        earlierCount = earlier.count
        let comparable = earlier.filter { $0.score != nil }
        if let day = comparable.first?.day {
            let latestDay = comparable.filter { $0.day == day }
            if latestDay.allSatisfy({ $0.session.time != nil }), let latest = latestDay.compactMap(\.session.time).max() {
                last = latestDay.filter { $0.session.time == latest }
            } else {
                last = latestDay
            }
        } else {
            last = []
        }
        func leaders(estimated: Bool) -> [Entry] {
            guard anchor.rankingNote == nil else { return [] }
            let candidates = comparable.filter { $0.score?.estimated == estimated }
            let values = candidates.compactMap(\.score?.value)
            let winning = candidates.first?.score?.metric == .achievedMeters ? values.max() : values.min()
            return candidates.filter { $0.score?.value == winning }
        }
        best = leaders(estimated: false)
        bestEstimate = leaders(estimated: true)
        // Prefer the selected source. A leader from the other source is still
        // useful context when it is the only one available.
        let useEstimates = best.isEmpty || (selectedScore?.estimated == true && !bestEstimate.isEmpty)
        let ranked = useEstimates ? bestEstimate : best
        if let leader = ranked.first, let score = leader.score {
            benchmark = Benchmark(leader: leader, score: score, tieCount: ranked.count,
                                  onlyPriorOfSource: comparable.filter { $0.score?.estimated == score.estimated }.count == 1,
                                  difference: selectedScore?.difference(from: score))
        } else {
            benchmark = nil
        }
        chart = Set(comparable.map(\.day)).count >= 2 ? comparable : []
    }
}
