import SwiftUI
import SwiftData

struct WorkoutRestoreReview: View {
    @Environment(\.modelContext) private var writer
    @Environment(\.dismiss) private var dismiss
    let backup: ImportBackup
    @State private var plan: RestorePlan
    @State private var message: String?
    @State private var completed = false

    init(backup: ImportBackup, plan: RestorePlan) {
        self.backup = backup
        _plan = State(initialValue: plan)
    }

    var body: some View {
        NavigationStack {
            List {
                if completed {
                    Section {
                        Label("Restored \(newCounts.workouts) workouts and \(newCounts.pieces) pieces.", systemImage: "checkmark.circle")
                    }
                } else {
                    if let message {
                        Section { Text(message).foregroundStyle(.secondary) }
                    }
                    Section("Backup dates (UTC)") {
                        if let first = dates.min(by: { $0.value < $1.value }),
                           let last = dates.max(by: { $0.value < $1.value }) {
                            LabeledContent("Earliest", value: first.displayDate)
                            LabeledContent("Latest", value: last.displayDate)
                        } else {
                            Text("No dated workouts")
                        }
                    }
                    Section {
                        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                            GridRow {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                Text("Workouts")
                                Text("Pieces")
                            }
                            .font(.caption)
                            countRow("New", .new)
                            countRow("Identical", .identical)
                            countRow("Conflicting", .conflict)
                        }
                    } footer: {
                        Text("Restore adds the new records. A conflict skips the whole workout and its pieces.")
                    }
                    let conflicts = plan.items.indices.filter { plan.items[$0].status == .conflict }
                    if !conflicts.isEmpty {
                        Section("Groups with conflicts") {
                            ForEach(conflicts, id: \.self) { index in
                                conflictRow(plan.items[index].group)
                            }
                        }
                    }
                }
            }
            .navigationTitle(completed ? "Restore complete" : "Review backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(completed || !hasNew ? "Done" : "Cancel") { dismiss() }
                }
                if !completed && hasNew {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Restore", action: restore)
                    }
                }
            }
        }
    }

    private var dates: [WorkoutBackup.Binary64] { backup.archive.workouts.map(\.startDate) }
    private var newCounts: RestorePlan.Counts { plan.counts(.new) }
    private var hasNew: Bool { newCounts.workouts > 0 || newCounts.pieces > 0 }

    private func countRow(_ name: String, _ status: RestorePlan.Status) -> some View {
        let counts = plan.counts(status)
        return GridRow {
            Text(name).gridColumnAlignment(.leading)
            Text(counts.workouts.formatted())
            Text(counts.pieces.formatted())
        }
    }

    @ViewBuilder private func conflictRow(_ group: BackupGroup) -> some View {
        if let ref = group.workout {
            let workout = backup.archive.workouts[ref]
            DisclosureGroup(workout.title.isEmpty ? workout.startDate.displayDate : workout.title) {
                Text("Workout \(workout.id.uuidString)")
                ForEach(group.pieces, id: \.self) { ref in
                    Text("Piece \(backup.archive.pieces[ref].id.uuidString)")
                }
            }
        } else if let ref = group.pieces.first {
            Text("Unattached piece \(backup.archive.pieces[ref].id.uuidString)")
        }
    }

    private func restore() {
        do {
            switch try BackupStore.confirm(backup, plan: plan, for: writer) {
            case .completed:
                completed = true
            case .reviewAgain(let updated):
                plan = updated
                message = "Your workouts changed since the preview. Review the updated counts before restoring."
            }
        } catch {
            message = error.localizedDescription
        }
    }
}
