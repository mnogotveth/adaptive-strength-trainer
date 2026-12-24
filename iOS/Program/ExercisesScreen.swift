// «Мои упражнения»: список своих упражнений, создание, правка, убранные с возвратом.
// Правила справочника в Shared/Plan/CustomExercises.swift (покрыты самотестом).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ExercisesScreen: View {
    @Environment(PlanStore.self) private var plan
    @State private var editing: TrainingExercise?
    @State private var isCreating = false
    /// Почему не вернулось убранное: занятое название или ошибка записи.
    @State private var failure: String?

    private var all: [CustomExercise] { plan.program?.customExercises ?? [] }

    var body: some View {
        AirScroll {
            ScreenHeader(title: "Мои упражнения")
            AirSection(footer: ExerciseForm.noCountingText) {
                ForEach(all.filter { !$0.isRemoved }, id: \.exercise.code) { item in
                    Button { editing = item.exercise } label: {
                        LinkRow(title: item.exercise.name, subtitle: Self.details(item.exercise), showsChevron: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Открывает правку упражнения")
                }
                LinkButton("Создать упражнение") { isCreating = true }
                    .padding(.top, 6)
            }
            let removed = all.filter(\.isRemoved)
            if !removed.isEmpty {
                AirSection(title: "Убранные", footer: "Их нет в днях и в выборе, но в истории название остаётся.") {
                    if let failure { ProblemText(failure).padding(.bottom, 8) }
                    ForEach(removed, id: \.exercise.code) { item in
                        AdaptiveRow {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: item.exercise.name)
                                Text(verbatim: Self.details(item.exercise))
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        } trailing: {
                            LinkButton("Вернуть") { failure = plan.restoreExercise(code: item.exercise.code) }
                                .fixedSize()
                                .accessibilityLabel(Text(verbatim: "Вернуть \(item.exercise.name)"))
                        }
                        .padding(.vertical, 10)
                        .airRow()
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isCreating) { ExerciseForm(exercise: nil) }
        .sheet(item: $editing) { ExerciseForm(exercise: $0) }
    }

    private static func details(_ exercise: TrainingExercise) -> String {
        "\(exercise.equipment.title), шаг \(WeightText.kilograms(exercise.weightStepKg)) кг"
    }
}

extension TrainingExercise: Identifiable {
    var id: String { code }
}
