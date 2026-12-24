// Карточка упражнения: кто считает повторения, мышцы, шаги, ошибки, источник.
// Открывается из строки программы и из выбора упражнения.
// Содержание в Shared/Catalog (покрыто самотестом), источники в docs/research/exercise-sources.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ExerciseCard: View {
    /// Добавление в день: только при выборе упражнения.
    struct Adding {
        /// Почему добавлять нечего (уже в дне), или nil. Только это отключает кнопку.
        let blocked: String?
        /// Причина, по которой не добавилось, или nil.
        let action: () -> String?
    }

    private let name: String
    private let equipment: Equipment
    private let isBase: Bool
    /// nil у своего упражнения, которого нет в каталоге.
    private let technique: CatalogExercise?
    private let adding: Adding?
    /// Отказ последней попытки. Живёт в самой карточке: на карточке другого упражнения
    /// чужой причины быть не должно. Кнопка остаётся рабочей, попытку можно повторить.
    @State private var failure: String?

    init(exercise: TrainingExercise, adding: Adding? = nil) {
        (name, equipment, isBase) = (exercise.name, exercise.equipment, exercise.base != nil)
        technique = ExerciseCatalog.technique(for: exercise)
        self.adding = adding
    }

    init(item: CatalogExercise, adding: Adding? = nil) {
        (name, equipment, isBase) = (item.name, item.equipment, item.base != nil)
        technique = item
        self.adding = adding
    }

    var body: some View {
        AirScroll {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(title: name, subtitle: equipment.title)
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: ExerciseCatalog.countingText(isBase: isBase) + ".")
                        Text(verbatim: equipment.weightMeaning)
                            .foregroundStyle(Theme.secondaryText)
                    }
                } icon: {
                    Image(systemName: isBase ? "applewatch" : "hand.tap")
                        .foregroundStyle(Theme.accent)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
            }
            if let technique {
                details(technique)
            } else {
                Text("Это ваше упражнение, техники для него в каталоге нет.")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let adding {
                VStack(spacing: 0) {
                    if let failure {
                        BottomProblem(failure)
                            .padding(.horizontal, Theme.screenMargin)
                            .padding(.top, 12)
                    }
                    BottomBar(title: "Добавить в день", reason: adding.blocked) { failure = adding.action() }
                        .airBottomBar()
                }
                .background(Theme.background)
            }
        }
    }

    @ViewBuilder
    private func details(_ item: CatalogExercise) -> some View {
        AirSection(title: "Мышцы") {
            muscles("Основные", item.primary)
            if !item.secondary.isEmpty { muscles("Помогают", item.secondary) }
        }
        AirSection(title: "Как делать") {
            ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                line(step) {
                    Text(verbatim: "\(index + 1)")
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        AirSection(title: "Частые ошибки") {
            ForEach(item.mistakes, id: \.self) { mistake in
                line(mistake) {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityHidden(true)
                }
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            FootnoteText(ExerciseCatalog.disclaimer)
            if let url = item.sourceURL {
                Link(destination: url) {
                    Text(verbatim: "Источник: \(ExerciseCatalog.sourceName)")
                        .font(.footnote)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Открывает страницу на английском в браузере")
            }
        }
    }

    private func muscles(_ title: String, _ list: [Muscle]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Text(verbatim: Muscle.list(list))
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    private func line(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            mark().frame(minWidth: 20, alignment: .leading)
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
