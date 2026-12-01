import SwiftUI
import SwiftData

struct WorkoutsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ErgWorkout.startDate, order: .reverse) private var workouts: [ErgWorkout]

    @State private var showingAddSheet = false
    @State private var showingHealth = false
    @State private var deleteRow: ExportRow?
    @State private var undoStack: [ExportDeletion] = []
    @State private var operationError: String?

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
                        ForEach(items) { w in
                            NavigationLink {
                                WorkoutDetailView(workout: w)
                            } label: {
                                WorkoutListRow(workout: w)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { deleteRow = ExportRow(w) }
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
                    Button("Apple Health export", systemImage: "heart") { showingHealth = true }
                }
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
            .sheet(isPresented: $showingHealth) { HealthExportView() }
            .safeAreaInset(edge: .bottom) {
                if let token = undoStack.last {
                    HStack {
                        Text("Deleted \(token.row.meters) m")
                        Spacer()
                        Button("Undo") {
                            do {
                                try HealthExports.shared.undo(token, in: context.container)
                                undoStack.removeAll { $0.id == token.id }
                            } catch { operationError = error.localizedDescription }
                        }
                    }.padding().background(.regularMaterial)
                }
            }
            .confirmationDialog("Delete this workout?", isPresented: Binding(get: { deleteRow != nil }, set: { if !$0 { deleteRow = nil } }), presenting: deleteRow) { row in
                Button("Delete from Meter only", role: .destructive) { remove(row, both: false) }
                Button("Delete from Meter and Apple Health", role: .destructive) { remove(row, both: true) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Workout update", isPresented: Binding(get: { operationError != nil }, set: { if !$0 { operationError = nil } })) {
                Button("OK") {}
            } message: { Text(operationError ?? "") }
        }
    }

    private func remove(_ row: ExportRow, both: Bool) {
        Task {
            do { undoStack.append(try await HealthExports.shared.delete(row, both: both, in: context.container)) }
            catch { operationError = error.localizedDescription }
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
