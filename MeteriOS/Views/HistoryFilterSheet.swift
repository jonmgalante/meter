import SwiftUI

struct HistoryFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HistoryCriteria
    let apply: (HistoryCriteria) -> Void
    private let reps, meters, rests, totals: [Int]
    private let durations: [Int64]

    init(workouts: [ErgWorkout], criteria: HistoryCriteria, apply: @escaping (HistoryCriteria) -> Void) {
        _draft = State(initialValue: criteria)
        self.apply = apply
        let pieces = workouts.flatMap(\.pieces)
        reps = Set(pieces.map(\.reps)).sorted()
        meters = Set(pieces.filter { $0.targetDurationMsPerRep == nil }.map(\.metersPerRep)).sorted()
        durations = Set(pieces.compactMap(\.targetDurationMsPerRep)).sorted()
        rests = Set(pieces.compactMap(\.restSeconds)).sorted()
        totals = Set(workouts.map(\.totalMeters)).sorted()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Dates") {
                    dateBound("From", value: $draft.from)
                    dateBound("Through", value: $draft.through)
                    if !validDates { Text("Choose an end date on or after the start date.").font(.footnote) }
                }
                Section("Same recorded group") {
                    numberPicker("Reps", options: reps, selection: $draft.reps)
                    numberPicker("Distance per rep (m)", options: meters, selection: $draft.meters)
                    Picker("Time target per rep", selection: $draft.duration) {
                        Text("Any").tag(nil as Int64?)
                        ForEach(durations, id: \.self) { Text(WorkoutClock.string($0)).tag(Optional($0)) }
                    }
                    Picker("Rest", selection: $draft.rest) {
                        Text("Any").tag(HistoryCriteria.Rest.any)
                        Text("Unknown").tag(HistoryCriteria.Rest.unknown)
                        ForEach(rests, id: \.self) { seconds in
                            Text(TimeFormat.formatRest(seconds)).tag(HistoryCriteria.Rest.seconds(seconds))
                        }
                    }
                }
                Section("Session") {
                    numberPicker("Session total (m)", options: totals, selection: $draft.sessionTotal)
                }
                if draft != HistoryCriteria() {
                    Button("Clear Filters") { finish(HistoryCriteria()) }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { finish(draft) }.disabled(!validDates) }
            }
        }
    }

    private var validDates: Bool {
        guard let from = draft.from, let through = draft.through else { return true }
        return Calendar.current.compare(from, to: through, toGranularity: .day) != .orderedDescending
    }

    private func finish(_ criteria: HistoryCriteria) {
        apply(criteria)
        dismiss()
    }

    private func numberPicker(_ title: String, options: [Int], selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("Any").tag(nil as Int?)
            ForEach(options, id: \.self) { Text($0.formatted()).tag(Optional($0)) }
        }
    }

    @ViewBuilder private func dateBound(_ label: String, value: Binding<Date?>) -> some View {
        Toggle("\(label) date", isOn: Binding(get: { value.wrappedValue != nil },
                                             set: { value.wrappedValue = $0 ? Date() : nil }))
        if let date = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { value.wrappedValue ?? date }, set: { value.wrappedValue = $0 }),
                       displayedComponents: .date)
        }
    }
}
