import SwiftUI
import SwiftData

struct WorkoutsView: View {
    @Environment(\.modelContext) private var context
    @Environment(WorkoutDeletions.self) private var deletions
    @Query(sort: \ErgWorkout.startDate, order: .reverse) private var workouts: [ErgWorkout]

    @State private var showingAddSheet = false
    @State private var showingHealth = false
    @State private var deleteSelection: StoredWorkout?
    @State private var showingFilters = false
    @State private var criteria = HistoryCriteria()
    @State private var path: [HistoryRowTarget] = []
    @State private var readError: String?

    var body: some View {
        NavigationStack(path: navigationPath) {
            let days = criteria.sections(in: workouts)
            List {
                Section {
                    HStack {
                        Button("Filters", systemImage: "line.3.horizontal.decrease") { showingFilters = true }
                        Spacer()
                        Menu {
                            Picker("Order", selection: $criteria.oldestFirst) {
                                Text("Newest first").tag(false)
                                Text("Oldest first").tag(true)
                            }
                        } label: {
                            Label(criteria.oldestFirst ? "Oldest first" : "Newest first", systemImage: "arrow.up.arrow.down")
                        }
                    }
                    .buttonStyle(.borderless)
                    if criteria != HistoryCriteria() {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(criteria.descriptions.joined(separator: " · "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("Clear Filters") { criteria = HistoryCriteria() }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if days.isEmpty {
                    Text(workouts.isEmpty ? "No workouts yet" : "No matching workouts")
                        .foregroundStyle(.secondary)
                }
                ForEach(days) { day in
                    Section(WorkoutHistory.dateLabel(day.id)) {
                        ForEach(day.workouts, id: \.persistentModelID) { workout in
                            let target = HistoryRowTarget(workout)
                            NavigationLink(value: target) {
                                WorkoutListRow(workout: workout)
                            }
                            .accessibilityIdentifier("history-workout")
                            .swipeActions(edge: .leading) {
                                Button("Show Similar", systemImage: "square.on.square") {
                                    if let current = resolve(target) { criteria = .like(current) }
                                }
                                .tint(HealthStyle.accent)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    guard let selected = resolve(target) else { return }
                                    deleteSelection = StoredWorkout(selected)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .healthPage()
            .navigationTitle("Workouts")
            .searchable(text: $criteria.search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Title, notes, or 4x1k 2:30")
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .navigationDestination(for: HistoryRowTarget.self) { target in
                if let workout = target.attached {
                    WorkoutDetailView(workout: workout)
                } else {
                    ContentUnavailableView("Workout unavailable", systemImage: "list.bullet")
                }
            }
            .modifier(WorkoutBackupMenu())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Apple Health export", systemImage: "heart") { showingHealth = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Data")
                }
            }
            .sheet(isPresented: $showingHealth) { HealthExportView() }
            .confirmationDialog("Delete this workout?", isPresented: Binding(
                get: { deleteSelection != nil }, set: { if !$0 { deleteSelection = nil } }
            ), presenting: deleteSelection) { source in
                Button("Delete from Meter only", role: .destructive) { remove(source, both: false) }
                Button("Delete from Meter and Apple Health", role: .destructive) { remove(source, both: true) }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showingAddSheet) { AddDataSheet() }
            .sheet(isPresented: $showingFilters) {
                HistoryFilterSheet(workouts: workouts, criteria: criteria) { criteria = $0 }
            }
            .alert("Could not read workouts", isPresented: Binding(
                get: { readError != nil }, set: { if !$0 { readError = nil } }
            )) { Button("OK") {} } message: { Text(readError ?? "") }
        }
    }

    private func remove(_ source: StoredWorkout, both: Bool) {
        Task {
            do {
                _ = try await HealthExports.shared.delete(source, both: both, using: deletions, in: context) {
                    workouts.filter(criteria.predicate())
                }
            } catch { readError = error.localizedDescription }
        }
    }

    // A native link keeps its disclosure and accessibility behavior. A delayed
    // activation must pass the same live identity check as the row's swipe actions.
    private var navigationPath: Binding<[HistoryRowTarget]> {
        Binding(get: { path }, set: { next in
            if path.starts(with: next) {
                path = next
            } else if next.dropLast().elementsEqual(path), let requested = next.last, let current = resolve(requested) {
                path.append(HistoryRowTarget(current))
            }
        })
    }

    private func resolve(_ target: HistoryRowTarget) -> ErgWorkout? {
        guard HistoryRowActions.resolve(target, matching: criteria, in: workouts) != nil else { return nil }
        do {
            return try HistoryRowActions.resolve(target, matching: criteria, in: context.fetch(FetchDescriptor<ErgWorkout>()))
        } catch {
            readError = error.localizedDescription
            return nil
        }
    }
}

struct WorkoutListRow: View {
    let workout: ErgWorkout
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let pieces = WorkoutHistory.orderedPieces(workout)
        let title = workout.title.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty {
                Text(title).font(.headline)
            } else if pieces.isEmpty {
                Text("\(workout.totalMeters.formatted()) m session").font(.headline)
            }
            ForEach(pieces, id: \.persistentModelID) { piece in
                let target = HistoryTarget(piece)
                let standalone = pieces.count == 1 && target.reps == 1 && (target.meters ?? 0) > 0
                VStack(alignment: .leading, spacing: 3) {
                    Text(target.label)
                        .font(title.isEmpty && piece.persistentModelID == pieces.first?.persistentModelID ? .headline : .subheadline)
                    if target.rest != nil || target.reps > 1 {
                        Text(target.restLabel).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let pace = piece.avgSplitSecPer500, pace.isFinite, pace >= 0 {
                        let clock = TimeFormat.formatSplit(pace)
                        // Older logs can carry more than the usual tenth of a second.
                        let value = TimeFormat.parseSplitSeconds(clock) == pace ? clock : "\(pace) s"
                        Text("Recorded pace \(value) /500 m")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Recorded pace \(String(pace)) seconds per 500 meters")
                    }
                    if let measured = piece.measuredGroupWorkMs {
                        if measured >= 0 {
                            timeResult(standalone ? "Measured finish" : "Measured group work time", measured)
                        }
                    } else if standalone, let estimate = Self.estimatedFinish(pace: piece.avgSplitSecPer500, meters: piece.metersPerRep) {
                        timeResult("Estimated finish", estimate, approximate: true)
                    }
                    if target.duration != nil {
                        if let meters = piece.totalMeters {
                            Text("Recorded achieved distance \(meters.formatted()) m")
                                .accessibilityLabel("Recorded achieved distance \(meters.formatted()) meters")
                        } else {
                            Text("Achieved distance unknown").foregroundStyle(.secondary)
                        }
                    }
                }
                .font(.subheadline)
            }
            if !pieces.isEmpty {
                let work = WorkoutHistory.workMeters(pieces).map { "\($0.formatted()) m" } ?? "unavailable"
                let separator = typeSize.isAccessibilitySize ? "\n" : " · "
                Text("Work \(work)\(separator)Session \(workout.totalMeters.formatted()) m").font(.subheadline)
            } else if !title.isEmpty {
                Text("Session \(workout.totalMeters.formatted()) m").font(.subheadline)
            }
        }
        .monospacedDigit()
        .lineLimit(nil)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 3)
    }

    private func timeResult(_ label: String, _ milliseconds: Int64, approximate: Bool = false) -> some View {
        let clock = WorkoutClock.string(milliseconds)
        let spoken = Duration.milliseconds(milliseconds).formatted(.units(
            allowed: [.minutes, .seconds], width: .wide, fractionalPart: .init(lengthLimits: 0...3)
        ))
        return Text("\(label) \(approximate ? "≈" : "")\(clock)")
            .accessibilityLabel("\(label), \(spoken)")
    }

    static func estimatedFinish(pace: Double?, meters: Int) -> Int64? {
        guard let pace, pace.isFinite, pace > 0, meters > 0,
              let split = Decimal(string: String(pace), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        // Round the derived finish once, at the recorded split's precision (tenths through milliseconds).
        let digits = min(3, max(1, -split.exponent))
        var seconds = split * Decimal(meters) / 500
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &seconds, digits, .plain)
        let milliseconds = rounded * 1000
        guard milliseconds >= 0, milliseconds <= Decimal(Int64.max) else { return nil }
        return NSDecimalNumber(decimal: milliseconds).int64Value
    }
}
