import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var deletions = WorkoutDeletions()

    var body: some View {
        VStack(spacing: 0) {
            if !deletions.stack.isEmpty || !deletions.pending.isEmpty {
                DeletedWorkoutBar(deletions: deletions)
                Divider()
            }

            WorkoutTabs()
        }
        .environment(deletions)
        .onChange(of: phase, initial: true) { _, current in
            if current == .active { Task { await HealthExports.shared.resumePending(in: context.container) } }
        }
        .safeAreaInset(edge: .top) {
            if let message = HealthExports.shared.message {
                HStack {
                    Text(message).font(.footnote)
                    Spacer()
                    Button("Dismiss") { HealthExports.shared.message = nil }
                }.padding(.horizontal).padding(.vertical, 6).background(.regularMaterial)
            }
        }
    }
}
