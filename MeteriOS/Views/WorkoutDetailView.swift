import SwiftUI
import SwiftData

struct WorkoutDetailView: View {
    let workout: ErgWorkout

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HealthStyle.sectionSpacing) {

                HealthMetricHeader(
                    label: "TOTAL",
                    value: Formatters.meters(workout.totalMeters),
                    sublabel: WorkoutHistory.dateLabel(workout.startDate)
                )

                if !workout.pieces.isEmpty {
                    HealthSectionHeader(title: "Pieces")

                    HealthCard {
                        let pieces = WorkoutHistory.orderedPieces(workout)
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

                if let work = WorkoutHistory.workMeters(workout.pieces), workout.totalMeters > work {
                    HealthSectionHeader(title: "Warmup / Cooldown")

                    HealthCard {
                        HStack {
                            Text("Extra meters")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(Formatters.meters(workout.totalMeters - work))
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

                Spacer(minLength: 8)
            }
            .padding(.horizontal, HealthStyle.pageHorizontalPadding)
            .padding(.bottom, 16)
        }
        .healthPage()
        .navigationTitle(workout.title.isEmpty ? "Rowing" : workout.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PieceRow: View {
    let piece: ErgPiece

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(piece.reps) × \(piece.metersPerRep)m")
                    .font(.subheadline)

                HStack(spacing: 10) {
                    if let rest = piece.restSeconds {
                        Text("Rest \(TimeFormat.formatRest(rest))")
                    }
                    if let split = piece.avgSplitSecPer500 {
                        Text("\(TimeFormat.formatSplit(split))/500m")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Text(HistoryTarget(piece).workMeters.map { Formatters.meters($0) } ?? "—")
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .padding(.vertical, 12)
    }
}
