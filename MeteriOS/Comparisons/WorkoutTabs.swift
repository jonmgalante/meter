import SwiftData
import SwiftUI

private enum MeterTab { case summary, workouts }

@Observable
private final class ComparisonNavigation {
    var tab = MeterTab.summary
    var selected: PersistentIdentifier?
}

struct WorkoutTabs: View {
    @State private var navigation = ComparisonNavigation()

    var body: some View {
        TabView(selection: $navigation.tab) {
            SummaryView(initialRange: .month, initialDate: Date())
                .tag(MeterTab.summary)
                .tabItem { Label("Summary", systemImage: "heart.text.square") }

            ZStack {
                // Keep the original log mounted, including its current filters,
                // navigation stack and scroll position, while viewing results.
                WorkoutsView()
                    .opacity(navigation.selected == nil ? 1 : 0)
                    .allowsHitTesting(navigation.selected == nil)
                    .accessibilityHidden(navigation.selected != nil)
                if let id = navigation.selected {
                    WorkoutComparisonView(selectedID: id) { navigation.selected = nil }
                }
            }
            .tag(MeterTab.workouts)
            .tabItem { Label("Workouts", systemImage: "list.bullet") }
        }
        .environment(navigation)
    }
}

struct WorkoutComparisonButton: View {
    let workout: ErgWorkout
    @Environment(ComparisonNavigation.self) private var navigation: ComparisonNavigation?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let navigation {
            Button("Compare similar", systemImage: "chart.xyaxis.line") {
                let id = workout.persistentModelID
                if navigation.tab == .workouts { dismiss() }
                navigation.selected = id
                navigation.tab = .workouts
            }
        }
    }
}
