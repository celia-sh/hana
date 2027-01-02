import Foundation
import SwiftUI

enum DisciplineModeDraftMode: String, CaseIterable, Identifiable {
    case weekly
    case recurring
    case single

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weekly:
            String(localized: "按星期")
        case .recurring:
            String(localized: "按周期")
        case .single:
            String(localized: "仅单次")
        }
    }
}

struct DisciplineModeAllowedDaysGrid: View {
    let cycleLengthDays: Int
    let dayLabels: [Int: String]
    let accessibilityLabels: [Int: String]
    @Binding var allowedDayNumbers: Set<Int>

    // Seven columns, like a calendar week: a weekly cycle fits on one row and longer
    // cycles wrap into whole weeks.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)

    init(
        cycleLengthDays: Int,
        allowedDayNumbers: Binding<Set<Int>>,
        dayLabels: [Int: String] = [:],
        accessibilityLabels: [Int: String] = [:]
    ) {
        self.cycleLengthDays = cycleLengthDays
        self._allowedDayNumbers = allowedDayNumbers
        self.dayLabels = dayLabels
        self.accessibilityLabels = accessibilityLabels
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(1...cycleLengthDays, id: \.self) { day in
                let isAllowed = allowedDayNumbers.contains(day)
                Button {
                    toggle(day)
                } label: {
                    Text(dayLabels[day] ?? "\(day)")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isAllowed ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            isAllowed ? AnyShapeStyle(.tint) : AnyShapeStyle(.fill.tertiary),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(accessibilityLabels[day] ?? String(localized: "第 \(day) 天"))
                .accessibilityAddTraits(isAllowed ? .isSelected : [])
            }
        }
        .onChange(of: cycleLengthDays) { _, newValue in
            allowedDayNumbers = Set(allowedDayNumbers.filter { (1...newValue).contains($0) })
            if allowedDayNumbers.isEmpty {
                allowedDayNumbers = [1]
            }
            if allowedDayNumbers.count == newValue {
                allowedDayNumbers.remove(newValue)
            }
        }
    }

    private func toggle(_ day: Int) {
        if allowedDayNumbers.contains(day) {
            allowedDayNumbers.remove(day)
        } else {
            allowedDayNumbers.insert(day)
        }
    }
}

struct DisciplineModeSingleDurationEditor: View {
    @Binding var duration: DisciplineModeSingleDuration

    var body: some View {
        Stepper(value: $duration.days, in: 0...365) {
            LabeledContent("天", value: "\(duration.days)")
        }
        Stepper(value: $duration.hours, in: 0...23) {
            LabeledContent("小时", value: "\(duration.hours)")
        }
        Stepper(value: $duration.minutes, in: 0...59) {
            LabeledContent("分钟", value: "\(duration.minutes)")
        }
    }
}
