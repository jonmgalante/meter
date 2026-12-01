import SwiftUI

enum PieceEditorField: Hashable {
    case reps(UUID), target(UUID), rest(UUID), split(UUID), measured(UUID), achieved(UUID)

    static func order(for piece: PieceDraft) -> [Self] {
        let id = piece.id
        var fields: [Self] = [.reps(id), .target(id), .rest(id), .split(id), .measured(id)]
        if piece.targetKind == .duration && piece.distanceEntry != .unknown {
            fields.append(.achieved(id))
        }
        return fields
    }
}

struct PieceDraftRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var draft: PieceDraft
    let focus: FocusState<PieceEditorField?>.Binding
    let isLastGroup: Bool

    private var fieldPair: AnyLayout {
        if typeSize >= .xxLarge { return AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) }
        return AnyLayout(HStackLayout(alignment: .bottom, spacing: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Target per rep")
                if typeSize.isAccessibilitySize {
                    targetPicker.pickerStyle(.menu)
                        .accessibilityIdentifier("piece-target-kind")
                } else {
                    targetPicker.pickerStyle(.segmented)
                }
            }
            fieldPair {
                input("Repetitions", value: $draft.repsText, field: .reps(draft.id), identifier: "reps",
                      prompt: "e.g. 4", keyboard: .numberPad)
                if draft.targetKind == .distance {
                    input("Distance per rep (m)", value: $draft.metersText, field: .target(draft.id),
                          identifier: "meters (e.g. 1k)", prompt: "e.g. 1000 or 1k",
                          spokenLabel: "Distance per rep, meters")
                } else {
                    input("Time per rep (m:ss)", value: $draft.durationText, field: .target(draft.id),
                          identifier: "Target time per rep (m:ss)", prompt: "e.g. 5:00",
                          spokenLabel: "Target time per rep, minutes and seconds")
                }
            }
            if let total = draft.totalMeters {
                Text("Group distance \(Formatters.meters(total))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            fieldPair {
                input("Rest between reps (m:ss)", value: $draft.restText, field: .rest(draft.id), identifier: "rest (e.g. 2:30r)",
                      prompt: "Unknown", spokenLabel: "Rest between reps, minutes and seconds")
                input("Recorded split", value: $draft.splitText, field: .split(draft.id),
                      identifier: "avg split (e.g. 1:59.1)", prompt: "e.g. 1:59.1", detail: "m:ss.s / 500 m",
                      spokenLabel: "Recorded split, time per 500 meters")
            }
            VStack(alignment: .leading, spacing: 4) {
                input("Group work time", value: $draft.measuredText, field: .measured(draft.id),
                      identifier: "measured-group-work", prompt: "e.g. 7:30.125", detail: "m:ss.fff",
                      spokenLabel: "Measured group work time excluding rest, minutes and seconds")
                Text("Measured time, excluding rest")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if draft.targetKind == .duration {
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Achieved distance")
                    Picker("Achieved distance", selection: $draft.distanceEntry) {
                        Text("Unknown").tag(DistanceEntry.unknown)
                        Text("Group total").tag(DistanceEntry.total)
                        Text("By rep").tag(DistanceEntry.byRep)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityIdentifier("piece-achieved-distance")
                }
                if draft.distanceEntry == .total {
                    input("Achieved total (m)", value: $draft.achievedText, field: .achieved(draft.id),
                          identifier: "Achieved meters for whole group", prompt: "e.g. 2000", keyboard: .numberPad,
                          spokenLabel: "Achieved group distance, meters")
                } else if draft.distanceEntry == .byRep {
                    input("Achieved per rep (m)", value: $draft.repMetersText, field: .achieved(draft.id),
                          identifier: "Meters by rep, separated by commas", prompt: "e.g. 950, 1025",
                          spokenLabel: "Achieved meters per rep, separated by commas")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var targetPicker: some View {
        Picker("Target per rep", selection: $draft.targetKind) {
            Text("Distance").tag(GroupTargetKind.distance)
            Text("Duration").tag(GroupTargetKind.duration)
        }
        .labelsHidden()
    }

    private func fieldLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
    }

    private func input(_ title: LocalizedStringKey, value: Binding<String>, field: PieceEditorField,
                       identifier: String, prompt: LocalizedStringKey, keyboard: UIKeyboardType = .default,
                       detail: LocalizedStringKey? = nil, spokenLabel: LocalizedStringKey? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldLabel(title)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            TextField(title, text: value, prompt: Text(prompt))
                .textFieldStyle(.roundedBorder)
                .keyboardType(keyboard)
                .focused(focus, equals: field)
                .submitLabel(isLastGroup && field == PieceEditorField.order(for: draft).last ? .done : .next)
                .accessibilityLabel(Text(spokenLabel ?? title))
                .accessibilityIdentifier(identifier)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
