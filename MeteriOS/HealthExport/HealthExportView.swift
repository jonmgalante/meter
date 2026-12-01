import SwiftUI
import SwiftData

struct HealthExportView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var exports = HealthExports.shared
    @State private var first = Date()
    @State private var last = Date()
    @State private var zoneID = TimeZone.current.identifier
    @State private var preview: [ExportPreview]?
    @State private var overrides: [UUID: HealthSpan] = [:]
    @State private var selected: Set<UUID> = []
    @State private var timing: ExportPreview?
    @State private var working = false
    @State private var sending = false
    @State private var notice: String?
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Historical rowing distance") {
                    Picker("Log time zone", selection: $zoneID) {
                        ForEach(Self.zones, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                    DatePicker("From", selection: $first, displayedComponents: .date)
                    DatePicker("Through", selection: $last, displayedComponents: .date)
                    Text("Confirm the zone in which you logged these dates. Date-only rows use one user-entered Rowing Distance sample at local noon, with the same start and end. Session meters include warmup and cooldown.")
                        .font(.footnote)
                    Button("Preview date range") { Task { await refresh() } }
                        .disabled(first > last && !HealthSpan.calendar(zone).isDate(first, inSameDayAs: last))
                }
                if let preview {
                    Section("Preview") {
                        LabeledContent("Distinct sessions", value: "\(Set(preview.map(\.row.id)).count)")
                        let valid = preview.filter { $0.status != .ambiguous }
                        LabeledContent("Meters with unique IDs", value: meters(valid))
                        ForEach(ExportStatus.allCases, id: \.self) { status in
                            let rows = preview.filter { $0.status == status }
                            LabeledContent(status.rawValue, value: "\(rows.count) · \(meters(rows))")
                        }
                        Button("Export selected rows (\(selected.count))") { confirm = true }
                            .disabled(selected.isEmpty)
                    }
                    Section("Sessions") {
                        ForEach(preview) { item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    if item.canExport {
                                        Button {
                                            if selected.contains(item.row.id) { selected.remove(item.row.id) } else { selected.insert(item.row.id) }
                                        } label: {
                                            Image(systemName: selected.contains(item.row.id) ? "checkmark.circle.fill" : "circle")
                                        }.accessibilityLabel(selected.contains(item.row.id) ? "Deselect row" : "Select row")
                                    }
                                    Text(item.row.title.isEmpty ? "Rowing" : item.row.title).bold()
                                    Spacer()
                                    Text("\(item.row.meters) m")
                                }
                                let logZone = item.value.flatMap { TimeZone(identifier: $0.span.zone) } ?? zone
                                Text("\(item.row.day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: logZone))) · \(item.status.rawValue)")
                                Text(item.detail).font(.footnote)
                                if let span = item.value?.span {
                                    Text("\(span.kind == .workout ? "Indoor rowing" : "Distance") · \(span.end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: TimeZone(identifier: span.zone) ?? zone))) · \(span.zone)")
                                        .font(.footnote)
                                }
                                if item.status != .ambiguous {
                                    Button("Review timing") { timing = item }
                                        .accessibilityIdentifier("health-timing-" + item.row.id.uuidString)
                                    if overrides[item.row.id] != nil {
                                        Button("Use date-only distance") { overrides[item.row.id] = nil; Task { await refresh() } }
                                    }
                                }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                HealthAutomaticSettings(exports: exports)
                if let notice { Section { Text(notice) } }
            }
            .environment(\.timeZone, zone)
            .disabled(working)
            .navigationTitle("Apple Health export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(sending) } }
            .interactiveDismissDisabled(sending)
            .onAppear {
                guard preview == nil, let rows = try? ExportRow.all(context.container), let day = rows.map(\.day).min() else { return }
                first = min(first, day)
            }
            .onChange(of: first) { invalidate() }
            .onChange(of: last) { invalidate() }
            .onChange(of: zoneID) { overrides = [:]; invalidate() }
            .sheet(item: $timing) { item in
                HealthTimingForm(rowDay: item.row.start, zone: zone, elapsed: item.row.elapsed, previous: item.value?.span, justCompleted: false) { span in
                    overrides[item.row.id] = span
                    Task { await refresh() }
                }
            }
            .alert("Export \(selected.count) selected sessions to Apple Health?", isPresented: $confirm) {
                Button("Export to Apple Health") { Task { await send() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Confirm \(zoneID) for new date-only samples at 12 noon. Each row with reviewed timing uses the interval and zone shown in its preview.")
            }
        }
    }

    private static let zones = Set(TimeZone.knownTimeZoneIdentifiers + [TimeZone.current.identifier]).sorted()
    private var zone: TimeZone { TimeZone(identifier: zoneID) ?? .current }
    private func meters(_ rows: [ExportPreview]) -> String {
        "\(rows.reduce(Decimal.zero) { $0 + Decimal($1.row.meters) }.formatted()) m"
    }
    private func invalidate() { preview = nil; selected = [] }

    private func refresh() async {
        working = true
        defer { working = false }
        do {
            let result = try await exports.preview(ExportRow.all(context.container), from: first, through: last, zone: zone, overrides: overrides)
            preview = result
            selected = Set(result.filter { $0.canExport && $0.status != .removed }.map(\.row.id))
        } catch { invalidate(); notice = error.localizedDescription }
    }
    private func send() async {
        guard !working, let preview else { return }
        working = true
        sending = true
        defer { sending = false }
        var success = 0
        var failures: [String] = []
        for row in preview where selected.contains(row.row.id) {
            do { try await exports.export(row, in: context.container); success += 1 }
            catch { failures.append("\(row.row.id.uuidString.prefix(8)): \(error.localizedDescription)") }
        }
        notice = (["Verified \(success) export\(success == 1 ? "" : "s")."] + failures).joined(separator: "\n")
        await refresh()
    }
}

struct HealthTimingForm: View {
    @Environment(\.dismiss) private var dismiss
    let zone: TimeZone
    let apply: (HealthSpan) -> Void
    @State private var mode: HealthSpan.Kind
    @State private var start: Date
    @State private var end: Date
    @State private var elapsedText: String
    @State private var interval = false
    @State private var error: String?

    init(rowDay: Date, zone: TimeZone, elapsed: Int64?, previous: HealthSpan?, justCompleted: Bool, apply: @escaping (HealthSpan) -> Void) {
        self.zone = previous.flatMap { TimeZone(identifier: $0.zone) } ?? zone
        self.apply = apply
        let date = justCompleted ? Date() : rowDay
        _start = State(initialValue: previous?.start ?? date)
        _end = State(initialValue: previous?.end ?? date)
        _mode = State(initialValue: previous?.kind == .workout || justCompleted ? .workout : .actualDistance)
        _interval = State(initialValue: previous?.kind == .actualDistance && previous?.start != previous?.end)
        let ms = previous.flatMap { $0.kind == .workout ? Int64(exactly: (($0.end.timeIntervalSince($0.start)) * 1000).rounded()) : nil } ?? elapsed
        _elapsedText = State(initialValue: ms.map { "\($0 / 1000)." + String(format: "%03d", Int($0 % 1000)) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Export", selection: $mode) {
                    Text("Distance alone").tag(HealthSpan.Kind.actualDistance)
                    Text("Indoor rowing workout").tag(HealthSpan.Kind.workout)
                }
                .accessibilityIdentifier("health-export-mode")
                if mode == .workout {
                    DatePicker("Finished at", selection: $end)
                    TextField("Whole-session elapsed (m:ss.s)", text: $elapsedText)
                        .accessibilityIdentifier("health-elapsed")
                    Text("Confirm actual finish and elapsed time for the entire session, including rest. Group times and splits are separate.").font(.footnote)
                } else {
                    Toggle("Use an actual interval", isOn: $interval)
                    if interval { DatePicker("Started at", selection: $start) }
                    DatePicker(interval ? "Ended at" : "Recorded at", selection: $end)
                }
                Text("Time zone · \(zone.identifier)").font(.footnote)
                if let error { Text(error) }
            }
            .environment(\.timeZone, zone)
            .navigationTitle("Confirm actual timing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm timing") {
                        do {
                            let span: HealthSpan
                            if mode == .workout {
                                guard let ms = HealthSpan.milliseconds(elapsedText) else { throw ExportFailure("Enter the whole-session elapsed time, such as 7:30.7.") }
                                span = try .workout(finish: end, elapsed: ms, zone: zone)
                            } else {
                                span = HealthSpan(kind: .actualDistance, zone: zone.identifier, start: interval ? start : end, end: end)
                            }
                            guard span.start <= span.end, span.end <= Date() else { throw ExportFailure("Confirm an interval that has already finished.") }
                            apply(span)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
    }
}
