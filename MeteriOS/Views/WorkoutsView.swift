import SwiftUI
import SwiftData

struct WorkoutsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.modelContext) private var context
    @Environment(WorkoutDeletions.self) private var deletions
    @Query(sort: \ErgWorkout.startDate, order: .reverse) private var workouts: [ErgWorkout]

    @State private var showingAddSheet = false
    @State private var showingHealth = false
    @State private var deleteSelection: StoredWorkout?
    @State private var showingFilters = false
    @State private var showingOrder = false
    @State private var criteria = HistoryCriteria()
    @State private var path: [HistoryRowTarget] = []
    @State private var readError: String?

    var body: some View {
        NavigationStack(path: navigationPath) {
            let days = criteria.sections(in: workouts)
            List {
                Section {
                    historyControls
                    if criteria != HistoryCriteria() {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(criteria.descriptions.joined(separator: " · "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button { criteria = HistoryCriteria() } label: {
                                Text("Clear Filters")
                                    .foregroundStyle(.primary)
                                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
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

    private var historyControls: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            filtersButton
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            sortButton
        }
        .buttonStyle(.plain)
        .tint(.primary)
    }

    private var filtersButton: some View {
        Button { showingFilters = true } label: {
            controlLabel("Filters", systemImage: "line.3.horizontal.decrease")
        }
    }

    private var sortButton: some View {
        Button { showingOrder = true } label: {
            controlLabel(orderTitle(criteria.oldestFirst), systemImage: "arrow.up.arrow.down")
        }
        .accessibilityHint("Choose the order of workouts")
        .popover(isPresented: $showingOrder) {
            VStack(alignment: .leading, spacing: 0) {
                orderOption(oldestFirst: false)
                Divider()
                orderOption(oldestFirst: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
            .padding(.horizontal, 16)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func orderTitle(_ oldestFirst: Bool) -> LocalizedStringKey {
        oldestFirst ? "Oldest first" : "Newest first"
    }

    private func orderOption(oldestFirst: Bool) -> some View {
        let selected = criteria.oldestFirst == oldestFirst
        return Button {
            criteria.oldestFirst = oldestFirst
            showingOrder = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                Text(orderTitle(oldestFirst))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func controlLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 8) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.primary)
        .multilineTextAlignment(.leading)
        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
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

private struct WorkoutListRow: View {
    let workout: ErgWorkout

    var body: some View {
        let pieces = WorkoutHistory.orderedPieces(workout)
        let title = workout.title.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 5) {
            if !title.isEmpty {
                Text(title).font(.headline)
            } else if pieces.isEmpty {
                Text("\(workout.totalMeters.formatted()) m session").font(.headline)
            }
            ForEach(pieces, id: \.persistentModelID) { piece in
                Text(HistoryTarget(piece).label)
                    .font(title.isEmpty && piece.persistentModelID == pieces.first?.persistentModelID ? .headline : .subheadline)
                let rest = piece.restSeconds.map { "\(TimeFormat.formatRest($0)) rest" }
                let split = piece.avgSplitSecPer500.map { "Avg \(TimeFormat.formatSplit($0)) /500 m" }
                if rest != nil || split != nil {
                    Text([rest, split].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if !pieces.isEmpty {
                let work = WorkoutHistory.workMeters(pieces).map { "\($0.formatted()) m" } ?? "unavailable"
                Text("Work \(work) · Session \(workout.totalMeters.formatted()) m").font(.subheadline)
            } else if !title.isEmpty {
                Text("Session \(workout.totalMeters.formatted()) m").font(.subheadline)
            }
        }
        .monospacedDigit()
        .padding(.vertical, 3)
    }
}
