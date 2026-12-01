import SwiftUI
import SwiftData

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TabView {
            SummaryView(initialRange: .month, initialDate: Date())
                .tabItem { Label("Summary", systemImage: "heart.text.square") }

            WorkoutsView()
                .tabItem { Label("Workouts", systemImage: "list.bullet") }
        }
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
