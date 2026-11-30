import SwiftUI
import SwiftData

struct WorkoutsView: View {
    @Environment(\.modelContext) private var context
    @Environment(WorkoutDeletions.self) private var deletions
    @Query(sort: \ErgWorkout.startDate, order: .reverse) private var workouts: [ErgWorkout]

    @State private var showingAddSheet = false
    @State private var deleteError: String?

    private var grouped: [(Date, [ErgWorkout])] {
        let dict = Dictionary(grouping: workouts) { $0.dayKey }
        return dict
            .map { ($0.key, $0.value.sorted(by: { $0.startDate > $1.startDate })) }
            .sorted(by: { $0.0 > $1.0 })
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(grouped, id: \.0) { day, items in
                    Section(Formatters.shortDate(day)) {
                        ForEach(items, id: \.persistentModelID) { w in
                            let target = WorkoutRowID(w)
                            NavigationLink {
                                WorkoutDetailView(workout: w)
                            } label: {
                                WorkoutListRow(workout: w)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    do { try deletions.delete(target, visible: workouts, in: context) }
                                    catch { deleteError = error.localizedDescription }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .healthPage()
            .navigationTitle("Workouts")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingAddSheet) {
                AddDataSheet()
            }
            .alert("Couldn’t delete workout", isPresented: Binding(
                get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }
            )) { Button("OK") {} } message: { Text(deleteError ?? "") }
        }
    }
}

private struct WorkoutListRow: View {
    let workout: ErgWorkout

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(workout.title.isEmpty ? "Rowing" : workout.title)
                    .font(.subheadline)

                if workout.pieces.count > 0 {
                    Text("\(workout.pieces.count) piece" + (workout.pieces.count == 1 ? "" : "s"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text(Formatters.meters(workout.totalMeters))
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}
