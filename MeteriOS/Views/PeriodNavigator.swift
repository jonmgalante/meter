import SwiftUI

struct PeriodNavigator: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let label: String
    let range: SummaryRange
    @Binding var anchorDate: Date
    let onChanged: () -> Void

    var body: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 8) {
            arrow("chevron.left", label: actionLabels.previous) { shift(-1) }

            Text(label)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)

            arrow("chevron.right", label: actionLabels.next) { shift(+1) }
                .disabled(!canGoForward)
        }
    }

    private var actionLabels: (previous: LocalizedStringKey, next: LocalizedStringKey) {
        switch range {
        case .day: ("Previous day", "Next day")
        case .week: ("Previous week", "Next week")
        case .month: ("Previous month", "Next month")
        case .year: ("Previous year", "Next year")
        }
    }

    private func arrow(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var canGoForward: Bool {
        let cal = Calendar.current
        let todayStart = startOfPeriod(for: Date(), range: range, cal: cal)
        let anchorStart = startOfPeriod(for: anchorDate, range: range, cal: cal)
        return anchorStart < todayStart
    }

    private func shift(_ direction: Int) {
        let cal = Calendar.current
        var next = anchorDate

        switch range {
        case .day:
            next = cal.date(byAdding: .day, value: direction, to: next) ?? next
        case .week:
            next = cal.date(byAdding: .day, value: 7 * direction, to: next) ?? next
        case .month:
            next = cal.date(byAdding: .month, value: direction, to: next) ?? next
        case .year:
            next = cal.date(byAdding: .year, value: direction, to: next) ?? next
        }

        // Clamp forward navigation to current period
        let todayStart = startOfPeriod(for: Date(), range: range, cal: cal)
        let nextStart = startOfPeriod(for: next, range: range, cal: cal)
        if nextStart > todayStart { next = Date() }

        anchorDate = next
        onChanged()
    }

    private func startOfPeriod(for date: Date, range: SummaryRange, cal: Calendar) -> Date {
        switch range {
        case .day:
            return cal.startOfDay(for: date)
        case .week:
            return cal.dateInterval(of: .weekOfYear, for: date)!.start
        case .month:
            return cal.dateInterval(of: .month, for: date)!.start
        case .year:
            return cal.dateInterval(of: .year, for: date)!.start
        }
    }
}
