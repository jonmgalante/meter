import Foundation

/// A clock entered as seconds, m:ss or h:mm:ss, with up to three fractional digits.
nonisolated enum WorkoutClock {
    static func parse(_ text: String) -> Int64? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let decimal = input.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(decimal.count) else { return nil }
        let parts = decimal[0].split(separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var seconds: Int64 = 0
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int64(part),
                  index == 0 || (part.count == 2 && n < 60), seconds <= (Int64.max - n) / 60 else { return nil }
            seconds = seconds * 60 + n
        }
        var fraction: Int64 = 0
        if decimal.count == 2 {
            let digits = decimal[1]
            guard (1...3).contains(digits.count), digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let ms = Int64(String(digits) + String(repeating: "0", count: 3 - digits.count)) else { return nil }
            fraction = ms
        }
        guard seconds <= (Int64.max - fraction) / 1000 else { return nil }
        return seconds * 1000 + fraction
    }

    static func string(_ milliseconds: Int64) -> String {
        guard milliseconds >= 0 else { return String(milliseconds) }
        let seconds = milliseconds / 1000
        let whole = "\(seconds / 60):" + String(format: "%02d", Int(seconds % 60))
        let ms = milliseconds % 1000
        guard ms != 0 else { return whole }
        var fraction = String(format: "%03d", Int(ms))
        while fraction.last == "0" { fraction.removeLast() }
        return whole + "." + fraction
    }
}
