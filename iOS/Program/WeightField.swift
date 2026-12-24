// Ввод планового веса: крупное поле и кнопки на шаг упражнения. Общий для анкеты и «Программы».
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct WeightField: View {
    let exercise: TrainingExercise
    @Binding var text: String
    var focusesOnAppear = false
    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    private var weight: Double? { WeightText.planWeight(fromInput: text, for: exercise) }

    private var range: ClosedRange<Double> { exercise.weightGrid.planRange }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let caption = exercise.equipment.weightCaption {
                FootnoteText(caption)
            }
            AdaptiveRow {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField(WeightText.kilograms(range.lowerBound), text: $text)
                        .keyboardType(.decimalPad)
                        .font(.system(size: size, weight: .semibold).monospacedDigit())
                        .fixedSize()
                        .focused($isFocused)
                        .accessibilityLabel(Text(verbatim: "\(exercise.name), \(spokenCaption) в килограммах"))
                    Text("кг")
                        .foregroundStyle(Theme.secondaryText)
                }
            } trailing: {
                HStack(spacing: 12) {
                    let label = "\(exercise.name), \(spokenCaption)"
                    StepButton(isUp: false, label: label, isEnabled: weight != range.lowerBound) { step(up: false) }
                    StepButton(isUp: true, label: label, isEnabled: weight != range.upperBound) { step(up: true) }
                }
            }
            if let note { FootnoteText(note) }
        }
        // Округление видно сразу в примечании, а в поле попадает после ввода:
        // менять цифры под пальцами нельзя.
        .onChange(of: isFocused) { _, focused in
            if !focused, let weight { text = WeightText.kilograms(weight) }
        }
        .onAppear { if focusesOnAppear { isFocused = true } }
    }

    private var spokenCaption: String { exercise.equipment.weightCaption?.lowercased() ?? "вес" }

    private var note: String? {
        guard let weight else { return "Введите \(PlanLimits.weightRangeText(exercise))" }
        guard WeightText.parse(text) != weight else { return nil }
        let place = exercise.equipment == .barbell ? " на штанге" : ""
        return "Ближайший вес\(place): \(WeightText.kilograms(weight)) кг"
    }

    private func step(up: Bool) {
        // Из неверного текста шаг возвращает к наименьшему весу (грифу): от чего-то считать надо.
        let delta = exercise.weightGrid.stepKg * (up ? 1 : -1)
        let next = weight.map { $0 + delta } ?? range.lowerBound
        text = WeightText.kilograms(min(max(next, range.lowerBound), range.upperBound))
    }
}
