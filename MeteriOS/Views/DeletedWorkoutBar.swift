import SwiftUI
import SwiftData

struct DeletedWorkoutBar: View {
    let deletions: WorkoutDeletions
    @Environment(\.modelContext) private var context
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            if let newest = deletions.stack.first {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Workout deleted").font(.subheadline.weight(.semibold))
                        Text(newest.label).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Undo") { undo(newest.id) }
                    if deletions.stack.count > 1 {
                        Menu {
                            ForEach(deletions.stack) { token in
                                Button("Undo \(token.label)") { undo(token.id) }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                        .accessibilityLabel("All deleted workouts")
                    }
                }
                .padding(.horizontal).padding(.vertical, 6)
            }
            ForEach(deletions.pending) { token in
                HStack {
                    Text(token.label).font(.caption)
                    Spacer()
                    Button("Retry Delete") {
                        do { try deletions.retryDelete(token.id, in: context) }
                        catch { failure = error.localizedDescription }
                    }
                    Button("Dismiss") {
                        do { try deletions.dismissFailedDelete(token.id, in: context) }
                        catch { failure = error.localizedDescription }
                    }
                }
                .padding(.horizontal).padding(.vertical, 6)
            }
        }
        .background(.bar)
        .alert("Couldn’t finish workout change", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) { Button("OK") {} } message: { Text(failure ?? "") }
    }

    private func undo(_ id: UUID) {
        do { try deletions.undo(id, in: context) }
        catch { failure = error.localizedDescription }
    }
}
