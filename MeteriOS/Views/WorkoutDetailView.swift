import SwiftUI
import SwiftData

struct WorkoutDetailView: View {
    let workout: ErgWorkout
    @Environment(\.modelContext) private var context
    @State private var editor: WorkoutEditSession?
    @State private var openError: String?
    @State private var repeatDraft: WorkoutDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HealthStyle.sectionSpacing) {

                HealthMetricHeader(
                    label: "TOTAL",
                    value: Formatters.meters(workout.totalMeters),
                    sublabel: Formatters.shortDate(workout.startDate)
                )
                if let elapsed = workout.sessionElapsedMs {
                    LabeledContent("Session elapsed (including rest)", value: WorkoutClock.string(elapsed))
                }

                if !workout.pieces.isEmpty {
                    HealthSectionHeader(title: "Pieces")

                    HealthCard {
                        let pieces = StoredWorkout.orderedPieces(workout)
                        VStack(spacing: 0) {
                            ForEach(pieces, id: \.persistentModelID) { p in
                                PieceRow(piece: p)
                                if p.persistentModelID != pieces.last?.persistentModelID {
                                    Divider().opacity(0.5)
                                }
                            }
                        }
                    }
                }

                if let extraMeters = workout.extraMeters, extraMeters > 0 {
                    HealthSectionHeader(title: "Warmup / Cooldown")

                    HealthCard {
                        HStack {
                            Text("Extra meters")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(Formatters.meters(extraMeters))
                                .fontWeight(.semibold)
                                .monospacedDigit()
                        }
                    }
                }

                if !workout.notes.isEmpty {
                    HealthSectionHeader(title: "Notes")
                    HealthCard {
                        Text(workout.notes)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Button("Repeat Workout", systemImage: "arrow.clockwise") {
                    guard repeatDraft == nil else { return }
                    repeatDraft = WorkoutDraft(repeating: StoredWorkout(workout).record)
                }
                WorkoutComparisonButton(workout: workout)
                Spacer(minLength: 8)
            }
            .padding(.horizontal, HealthStyle.pageHorizontalPadding)
            .padding(.bottom, 16)
        }
        .healthPage()
        .navigationTitle(workout.title.isEmpty ? "Rowing" : workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") {
                    guard editor == nil else { return }
                    do { editor = try WorkoutEditSession(selecting: WorkoutRowID(workout), in: context) }
                    catch { openError = error.localizedDescription }
                }
                .accessibilityLabel("Edit Workout")
            }
        }
        .sheet(item: $editor) { session in
            NavigationStack { AddWorkoutStructuredView(editing: session) }
        }
        .sheet(item: $repeatDraft) { draft in
            NavigationStack { AddWorkoutStructuredView(draft: draft) }
        }
        .alert("Couldn’t open editor", isPresented: Binding(
            get: { openError != nil }, set: { if !$0 { openError = nil } }
        )) { Button("OK") {} } message: { Text(openError ?? "") }
    }

}

private struct PieceRow: View {
    let piece: ErgPiece

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(PieceRecord(piece).targetLabel)
                    .font(.subheadline)

                HStack(spacing: 10) {
                    if let rest = piece.restSeconds {
                        Text("Rest \(TimeFormat.formatRest(rest))")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                GroupResultLabels(group: PieceRecord(piece))
            }

            Spacer()

            Text(piece.totalMeters.map { Formatters.meters($0) } ?? "Unknown distance")
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .padding(.vertical, 12)
    }
}
