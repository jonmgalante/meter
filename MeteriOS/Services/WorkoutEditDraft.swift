import Foundation

struct PieceDraft: Identifiable {
    let id: UUID
    var repsText: String
    var metersText: String
    var restText: String
    var splitText: String

    init(id: UUID = UUID(), repsText: String = "1", metersText: String = "",
         restText: String = "", splitText: String = "") {
        self.id = id
        self.repsText = repsText
        self.metersText = metersText
        self.restText = restText
        self.splitText = splitText
    }

    init(_ stored: PieceRecord) {
        let split = TimeFormat.formatSplit(stored.split)
        let splitText: String
        if let seconds = stored.split, TimeFormat.parseSplitSeconds(split)?.bitPattern != seconds.bitPattern {
            splitText = String(seconds)
        } else {
            splitText = split
        }
        self.init(id: stored.id, repsText: String(stored.reps), metersText: String(stored.meters),
                  restText: TimeFormat.formatRest(stored.rest), splitText: splitText)
    }

    var meters: Int? {
        let text = metersText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.hasSuffix("k") else { return Int(text) }
        let parts = text.dropLast().split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.contains(where: { !$0.isEmpty }),
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.dropFirst(3).allSatisfy({ $0 == "0" }) else { return nil }
        let digits = String(fraction.prefix(3))
        return Int(String(parts[0]) + digits + String(repeating: "0", count: 3 - digits.count))
    }

    static func workMeters(_ reps: Int, _ meters: Int) -> Int? {
        guard reps > 0, meters > 0 else { return nil }
        let (work, overflow) = reps.multipliedReportingOverflow(by: meters)
        return overflow ? nil : work
    }

    var totalMeters: Int? {
        guard let reps = Int(repsText), let meters else { return nil }
        return Self.workMeters(reps, meters)
    }

    func record(over original: PieceRecord?, order: Int) throws -> PieceRecord {
        let fields = original.map { PieceDraft($0) }
        var result = original ?? PieceRecord(id: id, order: order, reps: 1, meters: 0, rest: nil, split: nil)
        result.order = order
        if repsText != fields?.repsText {
            guard let n = Int(repsText), n > 0 else { throw WorkoutChangeError.invalid("reps") }
            result.reps = n
        }
        if metersText != fields?.metersText {
            guard let meters, meters > 0 else { throw WorkoutChangeError.invalid("meters per rep") }
            result.meters = meters
        }
        if restText != fields?.restText {
            result.rest = TimeFormat.parseRestSeconds(restText)
            guard result.rest != nil || restText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkoutChangeError.invalid("rest")
            }
        }
        if splitText != fields?.splitText {
            result.split = TimeFormat.parseSplitSeconds(splitText)
            guard result.split != nil || splitText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkoutChangeError.invalid("average split")
            }
        }
        if (repsText != fields?.repsText || metersText != fields?.metersText),
           result.reps > 0, result.meters > 0, Self.workMeters(result.reps, result.meters) == nil {
            throw WorkoutChangeError.invalid("group distance")
        }
        return result
    }
}

struct WorkoutDraft {
    let id: UUID
    var date: Date
    var title: String
    var totalText: String
    var notes: String
    var pieces: [PieceDraft]

    init(_ record: WorkoutRecord? = nil) {
        id = record?.id ?? UUID()
        date = record?.startDate ?? .now
        title = record?.title ?? ""
        totalText = record.map { String($0.total) } ?? ""
        notes = record?.notes ?? ""
        pieces = record?.pieces.map { PieceDraft($0) } ?? [PieceDraft(metersText: "2000")]
    }

    var values: NewWorkout? {
        guard let total = Int(totalText), total >= 0, workMeters != nil else { return nil }
        var groups: [NewWorkout.Group] = []
        for piece in pieces {
            guard let p = try? piece.record(over: nil, order: groups.count) else { return nil }
            groups.append(NewWorkout.Group(id: p.id, reps: p.reps, meters: p.meters, rest: p.rest, split: p.split))
        }
        return NewWorkout(id: id, day: Calendar.current.startOfDay(for: date), total: total, notes: notes, groups: groups)
    }

    var workMeters: Int? {
        var sum = 0
        for piece in pieces {
            guard let work = piece.totalMeters else { return nil }
            let (total, overflow) = sum.addingReportingOverflow(work)
            guard !overflow else { return nil }
            sum = total
        }
        return sum
    }

    func edited(_ original: WorkoutRecord, calendar: Calendar = .current) throws -> WorkoutRecord {
        var result = original
        if !WorkoutRecord.equalDate(date, original.startDate) && !calendar.isDate(date, inSameDayAs: original.startDate) {
            guard date.timeIntervalSinceReferenceDate.isFinite else { throw WorkoutChangeError.invalid("date") }
            result.startDate = calendar.startOfDay(for: date)
            result.dayKey = result.startDate
        }
        result.title = title
        result.notes = notes
        if totalText != String(original.total) {
            guard let total = Int(totalText), total >= 0 else { throw WorkoutChangeError.invalid("session total") }
            result.total = total
        }
        let ids = pieces.map(\.id)
        guard Set(ids).count == ids.count else { throw WorkoutChangeError.conflict }
        let existing = Dictionary(uniqueKeysWithValues: original.pieces.map { ($0.id, $0) })
        let order = PieceOrder.indices(for: ids, existing: existing)
        result.pieces = try pieces.enumerated().map { i, p in try p.record(over: existing[p.id], order: order[i]) }
        return result
    }
}

/// Keep the greatest number of original indices that can represent the requested order.
/// Equal indices sort by UUID. Subtracting the required steps turns the problem into
/// finding a longest nondecreasing subsequence of the retained indices.
private enum PieceOrder {
    static func indices(for ids: [UUID], existing: [UUID: PieceRecord]) -> [Int] {
        guard !ids.isEmpty else { return [] }
        if ids.allSatisfy({ existing[$0] != nil }) {
            let records = ids.compactMap { existing[$0] }
            if zip(records, records.dropFirst()).allSatisfy({ a, b in
                a.order < b.order || (a.order == b.order && a.id < b.id)
            }) { return records.map(\.order) }
        }
        var steps = Array(repeating: 0, count: ids.count)
        for i in ids.indices.dropFirst() { steps[i] = steps[i - 1] + (ids[i - 1] < ids[i] ? 0 : 1) }
        let maximum = Int.max - steps[ids.count - 1]
        var bases = Array(repeating: 0, count: ids.count)
        var predecessor = Array<Int?>(repeating: nil, count: ids.count)
        var tails: [Int] = []
        for (i, id) in ids.enumerated() {
            guard let original = existing[id] else { continue }
            let (base, overflow) = original.order.subtractingReportingOverflow(steps[i])
            guard !overflow, base <= maximum else { continue }
            bases[i] = base
            var low = 0, high = tails.count
            while low < high {
                let mid = low + (high - low) / 2
                if bases[tails[mid]] <= base { low = mid + 1 } else { high = mid }
            }
            if low > 0 { predecessor[i] = tails[low - 1] }
            if low == tails.count { tails.append(i) } else { tails[low] = i }
        }
        var anchors: [Int] = []
        var cursor = tails.last
        while let i = cursor { anchors.append(i); cursor = predecessor[i] }
        var base = 0
        if let first = anchors.last {
            let (before, overflow) = bases[first].subtractingReportingOverflow(first)
            base = overflow ? Int.min : before
        }
        return ids.indices.map { i in
            if anchors.last == i {
                base = bases[i]
                anchors.removeLast()
            } else if i > 0, steps[i] == steps[i - 1], base < (anchors.last.map { bases[$0] } ?? maximum) {
                base += 1
            }
            return base + steps[i]
        }
    }
}
