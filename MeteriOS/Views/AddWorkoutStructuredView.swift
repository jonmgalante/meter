import SwiftUI
import SwiftData

struct AddWorkoutStructuredView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutDraft
    @State private var writer = NewWorkoutWriter()
    @State private var errorMessage: String?
    private let edit: WorkoutEditSession?

    init(editing edit: WorkoutEditSession? = nil) {
        self.edit = edit
        _draft = State(initialValue: WorkoutDraft(edit?.original.record))
    }

    var body: some View {
        Form {
            Section("Workout") {
                DatePicker("Date", selection: $draft.date, displayedComponents: [.date])
                if edit != nil {
                    TextField("Title", text: $draft.title)
                }
                TextField("Total meters (e.g. 6000)", text: $draft.totalText)
                    .keyboardType(.numberPad)
                if let work = draft.workMeters {
                    LabeledContent("Pieces total", value: Formatters.meters(work))
                    if let total = Int(draft.totalText), total > work {
                        LabeledContent("Extra", value: Formatters.meters(total - work))
                    }
                }
            }

            Section {
                ForEach($draft.pieces) { $piece in
                    PieceDraftRow(draft: $piece)
                }
                .onDelete { draft.pieces.remove(atOffsets: $0) }
                .onMove { draft.pieces.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    draft.pieces.append(PieceDraft())
                } label: {
                    Label("Add piece", systemImage: "plus")
                }
            } header: {
                HStack {
                    Text("Pieces")
                    Spacer()
                    if edit != nil && draft.pieces.count > 1 { EditButton() }
                }
            }

            Section("Notes (optional)") {
                TextField("Anything else…", text: $draft.notes, axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityIdentifier("workout-notes")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .healthPage()
        .navigationTitle(edit == nil ? "Add Workout" : "Edit Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if edit != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(!canSave || writer.isSaving || writer.finished)
            }
        }
        .alert("Couldn’t save workout", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(errorMessage ?? "") }
    }

    private var canSave: Bool {
        if let edit { return (try? draft.edited(edit.original.record)) != nil }
        return draft.values != nil
    }

    private func save() {
        do {
            if let edit {
                if try edit.save(draft, in: context) { dismiss() }
            } else if try writer.save(draft, in: context.container) {
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PieceDraftRow: View {
    @Binding var draft: PieceDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("reps", text: $draft.repsText)
                    .keyboardType(.numberPad)
                    .frame(width: 52)

                Text("×")
                    .foregroundStyle(.secondary)

                TextField("meters (e.g. 1k)", text: $draft.metersText)

                Spacer()

                if let total = draft.totalMeters {
                    Text(Formatters.meters(total))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 10) {
                TextField("rest (e.g. 2:30r)", text: $draft.restText)
                TextField("avg split (e.g. 1:59.1)", text: $draft.splitText)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
