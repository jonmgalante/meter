import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

// Keep presentation state on Workouts while an Add autosave refreshes its toolbar.
struct WorkoutBackupMenu: ViewModifier {
    @Environment(\.modelContext) private var writer
    @State private var preparing = false
    @State private var files: BackupFiles?
    @State private var pickingFile = false
    @State private var review: Review?
    @State private var failure: Failure?

    private struct Review: Identifiable {
        let id = UUID()
        let backup: ImportBackup
        let plan: RestorePlan
    }

    private struct Failure: Identifiable {
        let id = UUID()
        let error: Error
        var retry: (() -> Void)?
    }

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Export & Share", systemImage: "square.and.arrow.up", action: export)
                    Button("Import Backup", systemImage: "square.and.arrow.down") { pickingFile = true }
                } label: {
                    Label("Workout backups", systemImage: "ellipsis.circle")
                }
                .disabled(preparing)
            }
        }
        .sheet(item: $files) { files in
            BackupActivity(files: files) { error in
                self.files = nil
                if let error { failure = Failure(error: error, retry: export) }
            }
        }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.json], onCompletion: selectFile)
        .sheet(item: $review) { review in
            WorkoutRestoreReview(backup: review.backup, plan: review.plan)
        }
        .alert(item: $failure) { failure in
            let title = Text("Workout backups")
            let message = Text(failure.error.localizedDescription)
            if let retry = failure.retry {
                return Alert(title: title, message: message, primaryButton: .default(Text("Retry"), action: retry),
                             secondaryButton: .cancel())
            }
            return Alert(title: title, message: message, dismissButton: .default(Text("OK")))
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
                failure = Failure(error: error, retry: export)
            }
        }
    }

    private func selectFile(_ result: Result<URL, Error>) {
        Task { @MainActor in
            preparing = true
            defer { preparing = false }
            do {
                let url = try result.get()
                let backup = try await Task.detached(priority: .userInitiated) { try ImportBackup.read(url) }.value
                preview(backup)
            } catch let error as CocoaError where error.code == .userCancelled {
                return
            } catch {
                failure = Failure(error: error)
            }
        }
    }

    private func preview(_ backup: ImportBackup) {
        do {
            review = try Review(backup: backup, plan: BackupStore.preview(backup, for: writer))
        } catch {
            failure = Failure(error: error, retry: { preview(backup) })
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
