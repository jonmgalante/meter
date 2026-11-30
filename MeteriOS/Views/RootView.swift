import SwiftUI

struct RootView: View {
    @State private var deletions = WorkoutDeletions()

    var body: some View {
        VStack(spacing: 0) {
            if !deletions.stack.isEmpty || !deletions.pending.isEmpty {
                DeletedWorkoutBar(deletions: deletions)
                Divider()
            }

            TabView {
                SummaryView(initialRange: .month, initialDate: Date())
                    .tabItem { Label("Summary", systemImage: "heart.text.square") }

                WorkoutsView()
                    .tabItem { Label("Workouts", systemImage: "list.bullet") }
            }
        }
        .environment(deletions)
    }
}
