// Экран подписи подхода: упражнение, вес, повторения и три кнопки запаса
// повторений. Нажатие на кнопку запаса сразу сохраняет подход.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct SetLabelScreen: View {
    @ObservedObject var controller: WorkoutController
    @State private var isConfirmingDiscard: Bool
    private enum Wheel { case weight, reps }
    @FocusState private var wheel: Wheel?

    init(controller: WorkoutController, isConfirmingDiscard: Bool = false) {
        self.controller = controller
        _isConfirmingDiscard = State(initialValue: isConfirmingDiscard)
    }

    var body: some View {
        if isConfirmingDiscard {
            ConfirmScreen(question: "Не сохранять подход?", destructive: "Не сохранять", cancel: "Вернуться",
                          confirm: { controller.discardSet() }, dismiss: { isConfirmingDiscard = false })
        } else {
            label
        }
    }

    private var label: some View {
        // Без ScrollView: иначе колёсико прокручивало бы экран, а не число.
        VStack(spacing: 3) {
            if let draft = controller.draft {
                ExercisePickerRow(exercises: controller.guide.exercises,
                                  selection: Binding(get: { controller.draft?.exercise ?? draft.exercise },
                                                     set: { controller.changeDraftExercise(to: $0) }))
                HStack(spacing: 4) {
                    WeightWheel(exercise: draft.exercise,
                                step: Binding(get: { controller.draft?.weightStep ?? draft.weightStep },
                                              set: { controller.draft?.weightStep = $0 }))
                        .focused($wheel, equals: .weight)
                        .wheelFrame(isActive: wheel == .weight)
                        .frame(maxWidth: .infinity)
                    Picker("Повторения", selection: Binding(get: { controller.draft?.reps ?? draft.reps },
                                                            set: { controller.draft?.reps = $0 })) {
                        // Где счёт плохой, пользователь просто правит число. У своего упражнения счёта
                        // нет, и колёсико стоит на цели подхода.
                        ForEach(0...WatchFlow.Limits.maxReps, id: \.self) { reps in
                            WheelNumber(value: "\(reps)", unit: "повт.")
                                .tag(reps)
                        }
                    }
                    .pickerStyle(.wheel)
                    .labelsHidden()
                    .focused($wheel, equals: .reps)
                    .wheelFrame(isActive: wheel == .reps)
                    // Вес шире: «102,5 кг» против «12 повт.».
                    .frame(width: 68)
                }
                Text("Сколько ещё смогли бы?")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                // Три одинаковые тихие кнопки: ответ это эталон исследования, и выделенный
                // вариант подталкивал бы к себе. Ответ и есть сохранение, одно касание.
                HStack(spacing: 4) {
                    ForEach(Recording.RepsInReserve.allCases, id: \.self) { rir in
                        Button { controller.saveSet(rir: rir) } label: {
                            Text(verbatim: rir.rawValue)
                                .font(.system(size: 20, weight: .semibold))
                        }
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                        .accessibilityLabel(Text(verbatim: "Запас \(rir.rawValue)"))
                    }
                }
                // На этом же месте «Конец подхода» и «Вернуться»: отметку, поставленную вторым
                // касанием, на часах уже не исправить.
                .guardedFromDoubleTap()
            } else {
                // Черновик приходит с очереди записи на мгновение позже снимка.
                ProgressView()
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, WatchTheme.bottomInset)
        .ignoresSafeArea(edges: .bottom)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CornerButton(systemImage: "xmark", label: "Не сохранять подход") { isConfirmingDiscard = true }
            }
        }
    }
}
