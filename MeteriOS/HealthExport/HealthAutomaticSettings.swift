import SwiftUI
import SwiftData

struct HealthAutomaticSettings: View {
    let exports: HealthExports
    @Environment(\.modelContext) private var context
    @State private var changing = false

    var body: some View {
        Section("Future workouts") {
            Toggle("Save rows to Apple Health", isOn: Binding(get: { exports.automatic }, set: { enabled in
                changing = true
                Task {
                    defer { changing = false }
                    do {
                        try await exports.setAutomatic(enabled)
                        if enabled { await exports.resumePending(in: context.container) }
                    } catch { exports.message = error.localizedDescription }
                }
            }))
            .disabled(changing || !exports.automatic && !exports.health.available)
            Text("After Meter saves a new row, it exports the session meters. Confirm a finish and whole-session elapsed time to include an indoor rowing workout. Turning this off pauses automatic exports.").font(.footnote)
            Button("Retry pending exports and removals") {
                changing = true
                Task {
                    await exports.resumePending(in: context.container, explicit: true)
                    changing = false
                }
            }.disabled(changing)
            if let message = exports.message { Text(message).font(.footnote) }
        }
    }
}
