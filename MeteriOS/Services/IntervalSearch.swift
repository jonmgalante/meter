import Foundation

/// A complete rep × distance expression, optionally followed by a recorded rest (e.g. 4x1k 2:30).
struct IntervalSearch {
    private static let pattern = #/\b([0-9]+)\s*[xX×]\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.([0-9]{1,3}))?(?:\s*([kK][mM]?|[mM]))?(?:\s+([0-9]+):([0-5][0-9])(?:\s*[rR])?)?(?![\p{L}\p{N}])/#
    private let reps: Int
    private let meters: Int
    let rest: Int?

    init?(whole text: String) {
        guard let match = text.wholeMatch(of: Self.pattern), let reps = Int(match.1) else { return nil }
        var digits = match.2.replacingOccurrences(of: ",", with: "")
        let fraction = String(match.3 ?? "")
        if match.4?.lowercased().hasPrefix("k") == true {
            digits += fraction + String(repeating: "0", count: 3 - fraction.count)
        } else if !fraction.allSatisfy({ $0 == "0" }) {
            return nil
        }
        guard let meters = Int(digits) else { return nil }
        if let minutes = match.5, let seconds = match.6 {
            guard let m = Int(minutes), let s = Int(seconds), m <= (Int.max - s) / 60 else { return nil }
            rest = m * 60 + s
        } else {
            rest = nil
        }
        self.reps = reps
        self.meters = meters
    }

    func matches(_ target: HistoryTarget) -> Bool {
        reps == target.reps && meters == target.meters && (rest == nil || rest == target.rest)
    }

    func occurs(in text: String) -> Bool {
        text.matches(of: Self.pattern).contains { match in
            guard let written = Self(whole: String(match.0)) else { return false }
            return reps == written.reps && meters == written.meters && (rest == nil || rest == written.rest)
        }
    }
}
