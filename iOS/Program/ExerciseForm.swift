// Создание и правка своего упражнения. Открывается из «Моих упражнений» и из выбора упражнения.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ExerciseForm: View {
    static let noCountingText = "Часы повторения этих упражнений не считают: после подхода число вводите сами."

    /// nil: создаётся новое.
    private let original: TrainingExercise?
    private let onCreated: (TrainingExercise) -> Void
    @State private var name: String
    @State private var equipment: Equipment
    @State private var step: Double
    @State private var bar: Double
    /// Почему не записалось.
    @State private var failure: String?
    @State private var confirmRemove = false
    @Environment(PlanStore.self) private var plan
    @Environment(\.dismiss) private var dismiss

    /// - Parameter name: начало названия для нового, например то, что искали и не нашли.
    init(exercise: TrainingExercise?, name: String = "", onCreated: @escaping (TrainingExercise) -> Void = { _ in }) {
        original = exercise
        self.onCreated = onCreated
        let equipment = exercise?.equipment ?? .dumbbell
        _name = State(initialValue: exercise?.name ?? name)
        _equipment = State(initialValue: equipment)
        _step = State(initialValue: exercise?.weightStepKg ?? equipment.defaultWeightStep)
        _bar = State(initialValue: exercise?.barWeightKg ?? Equipment.defaultBarWeight)
    }

    private var hasChanges: Bool {
        guard let original else { return !name.isEmpty }
        return name != original.name || step != original.weightStepKg || bar != original.barWeightKg ?? bar
    }

    var body: some View {
        NavigationStack {
            AirScroll {
                if let failure { ProblemText(failure) }
                AirSection(title: "Название") {
                    TextField("Например, жим гантелей", text: $name)
                        .airRow()
                }
                equipmentSection
                weightSection
                if original == nil {
                    FootnoteText(Self.noCountingText)
                } else {
                    removeSection
                }
            }
            .keyboardDoneButton()
            .navigationTitle(original == nil ? "Новое упражнение" : "Правка упражнения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BottomBar(title: original == nil ? "Создать" : "Сохранить",
                          reason: plan.program?.customNameError(name, code: original?.code), action: save)
                    .airBottomBar()
            }
        }
        // Смахнуть лист с введённым случайно нельзя, только через «Отмена».
        .interactiveDismissDisabled(hasChanges)
    }

    private var equipmentSection: some View {
        AirSection(title: "Снаряд", footer: equipment.weightMeaning
            + (original == nil ? " Снаряд потом поменять нельзя: от него зависит, что значит вес в старых записях." : "")) {
            if original == nil {
                ChoiceList(values: Equipment.allCases, selection: Binding(get: { equipment }, set: { new in
                    guard let new, new != equipment else { return }
                    equipment = new
                    // Шаг прежнего снаряда у нового может не существовать.
                    step = new.defaultWeightStep
                }), title: \.title)
            } else {
                Text(verbatim: equipment.title)
                    .airRow()
            }
        }
    }

    private var weightSection: some View {
        AirSection(title: "Вес", footer: original == nil ? "Шаг это разница между соседними весами в вашем зале."
            : "Плановые веса этого упражнения во всех днях приведутся к новой сетке.") {
            kilogramPicker("Шаг веса", selection: $step, values: equipment.weightSteps)
            if equipment == .barbell {
                kilogramPicker("Гриф", selection: $bar, values: Equipment.barWeights)
            }
        }
    }

    private func kilogramPicker(_ title: String, selection: Binding<Double>, values: [Double]) -> some View {
        FieldRow(title: title) {
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { Text(verbatim: "\(WeightText.kilograms($0)) кг").tag($0) }
            }
            .fieldMenu()
        }
    }

    // MARK: - Убрать

    @ViewBuilder
    private var removeSection: some View {
        if let original, let program = plan.program {
            // Отказ виден заранее, а не после подтверждения: проба на копии программы.
            let refusal: String? = { var copy = program; return copy.removeExercise(code: original.code) }()
            AirSection(footer: refusal.map { $0 + "." }) {
                LinkButton("Убрать упражнение") { confirmRemove = true }
                .disabled(refusal != nil)
                .confirmationDialog("Убрать «\(original.name)»?", isPresented: $confirmRemove, titleVisibility: .visible) {
                    Button("Убрать", role: .destructive) { finish(plan.removeExercise(code: original.code)) }
                } message: {
                    let days = program.days(with: original.code).map(\.title)
                    Text(verbatim: (days.isEmpty ? "Ни в одном дне его нет. "
                        : "Уйдёт из дней вместе с весами: \(days.joined(separator: ", ")). ")
                        + "Записи тренировок останутся, упражнение можно вернуть.")
                }
            }
        }
    }

    // MARK: - Запись

    private func save() {
        guard var changed = original else {
            // Код создаётся здесь, один раз на упражнение.
            let new = TrainingExercise.custom(name: name, equipment: equipment, weightStepKg: step,
                                              barWeightKg: equipment == .barbell ? bar : nil)
            failure = plan.addExercise(new)
            guard failure == nil else { return }
            // Из справочника: там название уже без пробелов по краям.
            onCreated(plan.program?.exercise(code: new.code) ?? new)
            dismiss()
            return
        }
        changed.name = name
        changed.weightStepKg = step
        changed.barWeightKg = equipment == .barbell ? bar : nil
        finish(plan.updateExercise(changed))
    }

    /// Лист закрывается, только если запись удалась: иначе правка пропала бы молча.
    private func finish(_ reason: String?) {
        failure = reason
        if reason == nil { dismiss() }
    }
}
