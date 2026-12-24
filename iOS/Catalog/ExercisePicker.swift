// Лист «Добавить упражнение»: поиск, базовые, свои, каталог по группам мышц, «Создать своё».
// Что делать с упражнением каталога (взять имеющееся, вернуть, создать), решает
// TrainingProgram.choice(for:) в Shared/Catalog, здесь только запись и показ.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ExercisePicker: View {
    let day: TrainingDay
    /// Ставит упражнение в день; возвращает причину отказа или nil.
    let onPick: (TrainingExercise) -> String?
    @State private var query = ""
    /// Отказ на «плюс» в списке. У карточки упражнения свой.
    @State private var failure: String?
    @State private var isCreating = false
    @Environment(PlanStore.self) private var plan
    @Environment(\.dismiss) private var dismiss

    init(day: TrainingDay, onPick: @escaping (TrainingExercise) -> String?) {
        self.day = day
        self.onPick = onPick
        #if DEBUG
        _query = State(initialValue: ProgramDemo.current?.query ?? "")
        #endif
    }

    var body: some View {
        let base = TrainingExercise.base.filter { ExerciseCatalog.matches(query, $0) }
        let own = (plan.program?.activeCustomExercises ?? []).filter { ExerciseCatalog.matches(query, $0) }
        let groups = MuscleGroup.allCases.map { group in
            (group, (plan.program?.newCatalogItems(in: group) ?? []).filter { ExerciseCatalog.matches(query, $0) })
        }.filter { !$0.1.isEmpty }
        NavigationStack {
            AirScroll {
                if !base.isEmpty {
                    AirSection(title: "Базовые", footer: ExerciseCatalog.countingText(isBase: true) + ".") {
                        ForEach(base) { row($0) }
                    }
                }
                if !own.isEmpty || !groups.isEmpty {
                    // Сказано до добавления, а не после первой тренировки.
                    FootnoteText("Дальше упражнения, где часы повторения не считают: после подхода число вводите сами.")
                        .padding(.bottom, -16)
                }
                if !own.isEmpty {
                    AirSection(title: "Свои") {
                        ForEach(own) { row($0) }
                    }
                }
                ForEach(groups, id: \.0) { group, items in
                    AirSection(title: group.title) {
                        ForEach(items) { row($0) }
                    }
                }
                if base.isEmpty, own.isEmpty, groups.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ничего не нашлось")
                            .font(.headline)
                        Text("Создайте своё упражнение: название уже подставится.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Название, мышца или снаряд")
            .navigationTitle("Добавить упражнение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    // Внизу, а не над списком: до верха прокрученного списка причину не видно.
                    if let failure { BottomProblem(failure) }
                    Button("Создать своё") { isCreating = true }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(.horizontal, Theme.screenMargin)
                .padding(.vertical, 10)
                .background(Theme.background)
            }
        }
        .sheet(isPresented: $isCreating) {
            // Созданное сразу попадает в день, искать его в списке не нужно.
            ExerciseForm(exercise: nil, name: query.trimmingCharacters(in: .whitespacesAndNewlines)) { failure = finish(onPick($0)) }
        }
    }

    // MARK: - Строки

    private func row(_ exercise: TrainingExercise) -> some View {
        let isInDay = day.contains(code: exercise.code)
        return PickerRow(name: exercise.name, equipment: exercise.equipment, isInDay: isInDay) {
            failure = finish(onPick(exercise))
        } card: {
            ExerciseCard(exercise: exercise, adding: .init(blocked: isInDay ? "Уже есть в дне «\(day.title)»" : nil) {
                finish(onPick(exercise))
            })
        }
    }

    private func row(_ item: CatalogExercise) -> some View {
        PickerRow(name: item.name, equipment: item.equipment, isInDay: false) {
            failure = finish(add(item))
        } card: {
            ExerciseCard(item: item, adding: .init(blocked: nil) { finish(add(item)) })
        }
    }

    /// Упражнение каталога сначала появляется в справочнике программы, потом в дне. Если второе
    /// не записалось, в «Моих упражнениях» останется строка, и повтор возьмёт её же.
    private func add(_ item: CatalogExercise) -> String? {
        guard let choice = plan.program?.choice(for: item) else { return "Программы ещё нет" }
        switch choice {
        case .ready(let exercise): return onPick(exercise)
        case .restore(let exercise): return plan.restoreExercise(code: exercise.code) ?? onPick(exercise)
        case .create(let exercise): return plan.addExercise(exercise) ?? onPick(exercise)
        }
    }

    /// Добавилось: лист закрывается. Причину показывает тот, где нажали.
    private func finish(_ reason: String?) -> String? {
        if reason == nil { dismiss() }
        return reason
    }
}

private struct PickerRow<Card: View>: View {
    let name: String
    let equipment: Equipment
    let isInDay: Bool
    let onAdd: () -> Void
    @ViewBuilder let card: Card

    var body: some View {
        HStack(spacing: 8) {
            NavigationLink {
                card
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name)
                        .font(.headline)
                    Text(verbatim: isInDay ? "\(equipment.title), уже в этом дне" : equipment.title)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Открывает технику")
            if !isInDay {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 56, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "Добавить \(name)"))
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }
}
