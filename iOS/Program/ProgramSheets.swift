// Короткие листы «Программы»: название дня и вес числом.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

/// Лист с одним полем и главной кнопкой.
private struct SmallSheet<Content: View>: View {
    let title: String
    let reason: String?
    /// Почему не записалось; nil: записано, лист закрывается.
    let onSave: () -> String?
    @ViewBuilder let content: Content
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AirScroll {
                if let failure { ProblemText(failure) }
                content
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BottomBar(title: "Сохранить", reason: reason) {
                    failure = onSave()
                    if failure == nil { dismiss() }
                }
                .airBottomBar()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DayTitleSheet: View {
    @State private var title: String
    private let onSave: (String) -> String?
    @FocusState private var isFocused: Bool

    init(title: String, onSave: @escaping (String) -> String?) {
        _title = State(initialValue: title)
        self.onSave = onSave
    }

    var body: some View {
        SmallSheet(title: "Название дня", reason: PlanLimits.titleError(title)) {
            onSave(title.trimmingCharacters(in: .whitespacesAndNewlines))
        } content: {
            TextField("Например, день ног", text: $title)
                .font(.title3)
                .focused($isFocused)
                .airRow()
                .onAppear { isFocused = true }
        }
    }
}

/// Вес числом: от грифа до сотни плюсом идти долго.
struct PlanWeightSheet: View {
    let item: PlannedExercise
    @State private var text: String
    private let onSave: (Double) -> String?

    init(item: PlannedExercise, onSave: @escaping (Double) -> String?) {
        self.item = item
        _text = State(initialValue: WeightText.kilograms(item.planWeightKg))
        self.onSave = onSave
    }

    var body: some View {
        let weight = WeightText.planWeight(fromInput: text, for: item.exercise)
        SmallSheet(title: item.exercise.name,
                   reason: weight == nil ? "Нужен \(PlanLimits.weightRangeText(item.exercise))" : nil) {
            weight.flatMap(onSave)
        } content: {
            WeightField(exercise: item.exercise, text: $text, focusesOnAppear: true)
        }
    }
}
