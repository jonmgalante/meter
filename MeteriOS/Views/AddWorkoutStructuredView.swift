import SwiftUI
import SwiftData

struct AddWorkoutStructuredView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutDraft
    @State private var writer = NewWorkoutWriter()
    @State private var errorMessage: String?
    @State private var healthTiming: HealthSpan?
    @State private var reviewHealthTiming = false
    private let edit: WorkoutEditSession?

    init(editing edit: WorkoutEditSession? = nil) {
        self.edit = edit
        _draft = State(initialValue: WorkoutDraft(edit?.original.record))
    }

    init(draft: WorkoutDraft) {
        edit = nil
        _draft = State(initialValue: draft)
    }

    var body: some View {
        Form {
            Section("Workout") {
                DatePicker("Date", selection: $draft.date, displayedComponents: [.date])
                if edit != nil {
                    TextField("Title", text: $draft.title)
                    TextField("Total meters (e.g. 6000)", text: $draft.totalText)
                        .keyboardType(.numberPad)
                } else {
                    newSessionTotal
                }
                VStack(alignment: .leading) {
                    Text("Session elapsed time (including rest)").font(.subheadline)
                    TextField("m:ss.fff", text: $draft.elapsedText)
                        .accessibilityIdentifier("session-elapsed")
                }
                if edit != nil, !draft.pieces.isEmpty, let work = draft.workMeters {
                    LabeledContent("Pieces total", value: Formatters.meters(work))
                    if let total = Int(draft.totalText), total > work {
                        LabeledContent("Extra", value: Formatters.meters(total - work))
                    }
                } else if edit != nil, !draft.pieces.isEmpty {
                    Text("Work distance is unknown. Enter the session total in meters.").font(.footnote)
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
                    if (edit != nil || draft.previous != nil) && draft.pieces.count > 1 { EditButton() }
                }
            }

            Section("Notes (optional)") {
                TextField("Anything else…", text: $draft.notes, axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityIdentifier("workout-notes")
            }
            if edit == nil, HealthExports.shared.automatic {
                Section("Apple Health") {
                    Text(healthTiming == nil ? "Distance alone at noon · \(TimeZone.current.identifier)" : "Confirmed actual timing")
                    if Calendar.current.isDateInToday(draft.date) {
                        Button("Just finished this session") { reviewHealthTiming = true }
                    }
                    if healthTiming != nil { Button("Use distance alone") { healthTiming = nil } }
                }
            }
            if let prior = draft.previous {
                Section("Previous results · \(Formatters.shortDate(prior.startDate))") {
                    if !prior.title.isEmpty { Text(prior.title) }
                    LabeledContent("Session total", value: Formatters.meters(prior.total))
                    if !prior.pieces.isEmpty, let work = GroupOutcome.sum(prior.pieces.map {
                        $0.outcome.workMeters(reps: $0.reps, metersPerRep: $0.meters)
                    }), prior.total > work {
                        LabeledContent("Extra meters", value: Formatters.meters(prior.total - work))
                    }
                    if let elapsed = prior.sessionElapsedMs { LabeledContent("Elapsed", value: WorkoutClock.string(elapsed)) }
                    ForEach(prior.pieces.indices, id: \.self) { index in
                        let group = prior.pieces[index]
                        VStack(alignment: .leading) {
                            Text(group.targetLabel)
                            if let rest = group.rest { Text("Rest \(TimeFormat.formatRest(rest))").font(.footnote) }
                            GroupResultLabels(group: group)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .healthPage()
        .navigationTitle(edit != nil ? "Edit Workout" : draft.previous == nil ? "Add Workout" : "Repeat Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if edit != nil || draft.previous != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }.disabled(!canSave || writer.isSaving || writer.finished)
            }
        }
        .onChange(of: draft.date) { healthTiming = nil }
        .onChange(of: draft.elapsedText) { healthTiming = nil }
        .sheet(isPresented: $reviewHealthTiming) {
            HealthTimingForm(rowDay: draft.date, zone: .current, elapsed: WorkoutClock.parse(draft.elapsedText),
                             previous: healthTiming, justCompleted: true) { healthTiming = $0 }
        }
        .alert("Couldn’t save workout", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("OK") {} } message: { Text(errorMessage ?? "") }
    }

    private var newSessionTotal: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Session total")
                TextField("Session total in meters", text: $draft.totalText, prompt: Text("e.g. 6000"))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("Total meters (e.g. 6000)")
                Text("m")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if !draft.pieces.isEmpty {
                if let known = draft.knownWorkMeters {
                    let total = Int(draft.totalText)
                    LabeledContent("Known work", value: Formatters.meters(known))
                        .font(.subheadline)
                    if let total, total < known {
                        Text("Enter at least \(Formatters.meters(known)) to include all known work.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    } else if draft.workMeters == nil {
                        Text("Some work distances are unknown. Enter the session total in meters.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if let total, total > known {
                        LabeledContent("Extra meters", value: Formatters.meters(total - known))
                            .font(.subheadline)
                    }
                } else {
                    Text("The combined work distance is too large. Check the pieces.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var canSave: Bool {
        if let edit { return (try? draft.edited(edit.original.record)) != nil }
        return draft.values != nil
    }

    private func save() {
        do {
            if let edit {
                if try edit.save(draft, in: context) { dismiss() }
            } else if try writer.save(draft, in: context.container, exports: .shared, timing: healthTiming) {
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
            Picker("Target per rep", selection: $draft.targetKind) {
                Text("Distance").tag(GroupTargetKind.distance)
                Text("Duration").tag(GroupTargetKind.duration)
            }.pickerStyle(.segmented)
            HStack(spacing: 10) {
                TextField("reps", text: $draft.repsText)
                    .keyboardType(.numberPad)
                    .frame(width: 52)

                Text("×")
                    .foregroundStyle(.secondary)

                if draft.targetKind == .distance {
                    TextField("meters (e.g. 1k)", text: $draft.metersText)
                } else {
                    TextField("Target time per rep (m:ss)", text: $draft.durationText)
                }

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
            VStack(alignment: .leading) {
                Text("Measured work time for whole group (excludes rest)").font(.subheadline)
                TextField("m:ss.fff", text: $draft.measuredText)
                    .accessibilityIdentifier("measured-group-work")
            }
            if draft.targetKind == .duration {
                Picker("Achieved distance", selection: $draft.distanceEntry) {
                    Text("Unknown").tag(DistanceEntry.unknown)
                    Text("Group total").tag(DistanceEntry.total)
                    Text("By rep").tag(DistanceEntry.byRep)
                }
                if draft.distanceEntry == .total {
                    TextField("Achieved meters for whole group", text: $draft.achievedText).keyboardType(.numberPad)
                } else if draft.distanceEntry == .byRep {
                    TextField("Meters by rep, separated by commas", text: $draft.repMetersText)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
