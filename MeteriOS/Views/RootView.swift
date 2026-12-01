import SwiftUI

struct RootView: View {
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
    }
}
