import Charts
import Combine
import SwiftData
import SwiftUI

struct WorkoutComparisonView: View {
    let selectedID: PersistentIdentifier
    let clear: () -> Void
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var result: Result<WorkoutComparison?, Error>?

    var body: some View {
        NavigationStack {
            Group {
                switch result {
                case nil:
                    ProgressView()
                case .failure(let error):
                    ContentUnavailableView("Couldn’t read workouts", systemImage: "externaldrive",
                                           description: Text(error.localizedDescription))
                case .success(.some(let report)):
                    List {
                        Section("Selected workout") {
                            if !report.selected.title.isEmpty { Text(report.selected.title).font(.headline) }
                            Text(report.selected.planLabel)
                            Text(stamp(report.selected)).foregroundStyle(.secondary)
                            if let metric = ComparisonScore.metric(for: report.selected.pieces) {
                                LabeledContent(metric.label, value: report.selectedScore?.text ?? "Result unavailable")
                            }
                        }
                        Section("Earlier results") {
                            if report.last.isEmpty {
                                Text(report.earlierCount == 0 ? "No prior match" : "No complete prior result")
                            } else {
                                results(report.last, label: report.last.count == 1 ? "Last comparable result" : "Last comparable date")
                            }
                            if let note = report.selected.rankingNote {
                                Text(note).foregroundStyle(.secondary)
                            } else {
                                results(report.best, label: "Personal best", showTies: true)
                                results(report.bestEstimate, label: "Best estimate", showTies: true)
                            }
                        }
                        if !report.chart.isEmpty {
                            Section("Progress over time") { ComparisonChart(entries: report.chart) }
                        }
                        ForEach(report.days) { day in
                            Section(day.date.formatted(date: .abbreviated, time: .omitted)) {
                                ForEach(day.entries) { entry in
                                    NavigationLink(value: entry.id) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(entry.session.title.isEmpty ? "Workout" : entry.session.title)
                                            Text(entry.score?.text ?? "Result unavailable")
                                                .monospacedDigit()
                                            if !entry.earlier {
                                                Text("Same day · order unknown").font(.caption)
                                            } else if let time = entry.session.time {
                                                Text(time, style: .time).font(.caption)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .healthPage()
                case .success(nil):
                    ContentUnavailableView("Workout unavailable", systemImage: "list.bullet")
                }
            }
            .navigationTitle("Compare similar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Clear comparison", action: clear) }
            }
            .navigationDestination(for: PersistentIdentifier.self) { id in ComparisonDetail(id: id) }
        }
        .onChange(of: selectedID, initial: true) { reload() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { reload() } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { change in
            if let writer = change.object as? ModelContext, writer.container === context.container { reload() }
        }
    }

    private func reload() {
        result = Result {
            try WorkoutComparison(selectedID: selectedID, history: ComparisonSession.read(in: context.container))
        }
    }

    private func stamp(_ session: ComparisonSession) -> String {
        if let time = session.time { return time.formatted(date: .abbreviated, time: .shortened) }
        return session.day?.formatted(date: .abbreviated, time: .omitted) ?? "Date unavailable"
    }

    @ViewBuilder
    private func results(_ entries: [WorkoutComparison.Entry], label: String, showTies: Bool = false) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                ForEach(entries) { entry in
                    if let score = entry.score {
                        Text("\(score.text) · \(stamp(entry.session))").monospacedDigit()
                    }
                }
                if showTies, entries.count > 1 {
                    Text("\(entries.count) tied results").font(.caption)
                }
            }
        }
    }
}

private struct ComparisonDetail: View {
    let id: PersistentIdentifier
    @Query private var workouts: [ErgWorkout]

    var body: some View {
        if let workout = workouts.first(where: { $0.persistentModelID == id }) {
            WorkoutDetailView(workout: workout)
        } else {
            ContentUnavailableView("Workout unavailable", systemImage: "list.bullet")
        }
    }
}

private struct ComparisonChart: View {
    let entries: [WorkoutComparison.Entry]

    var body: some View {
        let axis = entries.first?.score?.metric.axis ?? ""
        Chart(entries) { entry in
            if let score = entry.score {
                let source = score.estimated ? "Estimate" : "Measured"
                PointMark(x: .value("Date", entry.day, unit: .day), y: .value(axis, score.chartValue))
                    .symbol(by: .value("Source", source))
                    .foregroundStyle(by: .value("Source", source))
                    .accessibilityLabel("\(entry.day.formatted(date: .abbreviated, time: .omitted)), \(source)")
                    .accessibilityValue(score.text)
            }
        }
        .chartYAxisLabel(axis)
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 155)
        .accessibilityLabel("Progress over time, \(axis)")
    }
}
