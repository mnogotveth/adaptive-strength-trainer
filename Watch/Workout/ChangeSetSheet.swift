// «Изменить»: упражнение, вес и разминка следующего подхода.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ChangeSetSheet: View {
    @ObservedObject var controller: WorkoutController
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isWheelFocused: Bool

    var body: some View {
        NavigationStack {
            // Без ScrollView: иначе колёсико прокручивало бы экран, а не число.
            VStack(spacing: 4) {
                ExercisePickerRow(exercises: controller.guide.exercises,
                                  selection: Binding(get: { controller.guide.exercise },
                                                     set: { controller.select(exercise: $0) }))
                WeightWheel(exercise: controller.guide.exercise,
                            step: Binding(get: { controller.guide.weightStep },
                                          set: { controller.select(weightStep: $0) }))
                    .focused($isWheelFocused)
                    .wheelFrame(isActive: isWheelFocused)
                // Без плана разминку отмечать незачем: советов и счёта подходов там нет.
                if controller.guide.assignment != nil {
                    let isWarmup = Binding(get: { controller.guide.isWarmup }, set: { controller.setWarmup($0) })
                    // Вся строка это кнопка: сам Toggle вне списка ловит касание только
                    // на маленьком переключателе справа (проверено в симуляторе).
                    Button { isWarmup.wrappedValue.toggle() } label: {
                        Toggle("Разминка", isOn: isWarmup)
                            .allowsHitTesting(false)
                            .font(.footnote)
                            .tint(WatchTheme.button)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityRepresentation { Toggle("Разминка", isOn: isWarmup) }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, WatchTheme.bottomInset)
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                // Галочка вместо системного крестика: выбор применяется сразу, отменять нечего.
                ToolbarItem(placement: .cancellationAction) {
                    CornerButton(systemImage: "checkmark", label: "Готово") { dismiss() }
                }
            }
        }
    }
}

/// Строка с упражнением, касание открывает список.
struct ExercisePickerRow: View {
    let exercises: [TrainingExercise]
    @Binding var selection: TrainingExercise

    var body: some View {
        NavigationLink {
            ExerciseList(exercises: exercises, selection: $selection)
        } label: {
            HStack {
                Text(verbatim: selection.name)
                    .font(.footnote.weight(.semibold))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(WatchTheme.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(CapsuleButtonStyle(kind: .quiet, minHeight: 30))
        .accessibilityLabel(Text(verbatim: "Упражнение: \(selection.name)"))
    }
}

private struct ExerciseList: View {
    let exercises: [TrainingExercise]
    @Binding var selection: TrainingExercise
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(exercises, id: \.code) { exercise in
            Button {
                selection = exercise
                dismiss()
            } label: {
                HStack {
                    Text(verbatim: exercise.name)
                    Spacer()
                    if exercise == selection {
                        Image(systemName: "checkmark")
                            .foregroundStyle(WatchTheme.accent)
                    }
                }
            }
            .accessibilityAddTraits(exercise == selection ? .isSelected : [])
        }
    }
}

/// Стандартный Picker: на часах тот, на который нажали, сам берёт колёсико и сам
/// показывает, что выбран.
struct WeightWheel: View {
    let exercise: TrainingExercise
    @Binding var step: Int

    var body: some View {
        Picker("Вес, кг", selection: $step) {
            ForEach(0...exercise.weightGrid.maxStep, id: \.self) { step in
                let weight = WorkoutText.weight(step: step, exercise)
                WheelNumber(value: weight.value, unit: weight.unit)
                    .tag(step)
            }
        }
        // У другого упражнения своя сетка: колёсико заводится заново, а не переставляет
        // строки под старым положением.
        .id(exercise)
        .pickerStyle(.wheel)
        // Единица стоит у самого числа, а подпись сверху съела бы четверть колеса.
        .labelsHidden()
    }
}

extension View {
    /// Своя рамка колёсика: системная зелёная, а зелёный здесь значит «по плану».
    /// Синяя у того, которое крутит колёсико часов.
    func wheelFrame(isActive: Bool) -> some View {
        focusEffectDisabled()
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    // Непрозрачный серый: у второго колёсика системная рамка белая и просвечивала бы.
                    .strokeBorder(isActive ? WatchTheme.accent : WatchTheme.frame, lineWidth: 2)
                    .allowsHitTesting(false)
            }
    }
}

struct WheelNumber: View {
    let value: String
    let unit: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(verbatim: value)
                .font(.number(20))
            if let unit {
                Text(verbatim: unit)
                    .font(.system(size: 11))
                    .foregroundStyle(WatchTheme.secondaryText)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}
