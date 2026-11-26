import SwiftUI
import SwiftData
import UIKit

// Keep presentation state on Workouts while an Add autosave refreshes its toolbar.
struct WorkoutBackupMenu: ViewModifier {
    @Environment(\.modelContext) private var writer
    @State private var preparing = false
    @State private var files: BackupFiles?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Export & Share", systemImage: "square.and.arrow.up", action: export)
                } label: {
                    Label("Workout backups", systemImage: "ellipsis.circle")
                }
                .disabled(preparing)
            }
        }
        .sheet(item: $files) { files in
            BackupActivity(files: files) { error in
                self.files = nil
                errorMessage = error?.localizedDescription
            }
        }
        .alert("Export unavailable", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("Retry", action: export)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func export() {
        Task { @MainActor in
            preparing = true
            defer { preparing = false }
            do {
                let snapshot = try BackupStore.snapshot(for: writer)
                files = try await Task.detached(priority: .userInitiated) { try BackupFiles(snapshot) }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct BackupActivity: UIViewControllerRepresentable {
    let files: BackupFiles
    let finished: (Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [files.csvURL, files.jsonURL], applicationActivities: nil)
        controller.completionWithItemsHandler = { [files] _, _, _, error in
            withExtendedLifetime(files) { finished(error) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
