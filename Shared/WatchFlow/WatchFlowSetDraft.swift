import Foundation

extension WatchFlow {
    /// Подпись подхода, как её отправил пользователь: одно касание по кнопке
    /// запаса повторений сохраняет всё сразу.
    struct SetLabel: Sendable, Equatable {
        var exercise: TrainingExercise
        /// Вес номером шага сетки этого упражнения (`TrainingExercise.weightGrid`).
        var weightStep: Int
        /// Фактическое число повторений.
        var reps: Int
        var rir: Recording.RepsInReserve
    }

    /// Черновик подписи: то, что экран показывает сразу после подхода.
    ///
    /// Умолчания подобраны так, чтобы в обычном случае пользователь ничего не
    /// крутил, а только нажал кнопку запаса: упражнение то, с которым считали,
    /// повторения насчитанные, вес как в прошлом подходе этого упражнения. У своего
    /// упражнения счёта нет, и повторения стоят на том, что подсказал ход тренировки.
    struct SetDraft: Sendable, Equatable {
        let setNumber: Int
        /// С каким упражнением начат подход.
        let countedExercise: TrainingExercise
        /// nil: своё упражнение, счётчика не было.
        let countedReps: Int?
        /// Меняется только через `changeExercise(to:)`, чтобы вес сменился вместе с ним.
        private(set) var exercise: TrainingExercise
        var weightStep: Int
        var reps: Int
        /// Последний сохранённый вес каждого упражнения в этом сеансе.
        let lastWeightSteps: [TrainingExercise: Int]

        /// - Parameter suggestedReps: что поставить на колёсико, если счёта нет.
        init(setNumber: Int, countedExercise: TrainingExercise, countedReps: Int?,
             lastWeightSteps: [TrainingExercise: Int], suggestedReps: Int = 0) {
            self.setNumber = setNumber
            self.countedExercise = countedExercise
            self.countedReps = countedReps
            self.lastWeightSteps = lastWeightSteps
            exercise = countedExercise
            // Счётчик на шуме может насчитать больше, чем есть на колёсике:
            // значение вне списка Picker показать не сможет.
            reps = min(max(countedReps ?? suggestedReps, 0), Limits.maxReps)
            weightStep = lastWeightSteps[countedExercise] ?? countedExercise.weightGrid.startStep
        }

        var weightKg: Double {
            exercise.weightGrid.kg(step: weightStep)
        }

        /// Смена упражнения в подписи. Вес заменяется на последний вес нового
        /// упражнения (или наименьший вес его снаряда): вес приседа для жима стоя
        /// бессмыслен, а номер шага на чужой сетке значит другие килограммы.
        /// Повторения не трогаются: сколько раз человек поднял штангу, от
        /// названия упражнения не зависит. Выбор того же упражнения ничего не
        /// меняет, чтобы не стереть вес, уже выставленный вручную.
        mutating func changeExercise(to newExercise: TrainingExercise) {
            guard newExercise != exercise else { return }
            exercise = newExercise
            weightStep = lastWeightSteps[newExercise] ?? newExercise.weightGrid.startStep
        }

        func label(rir: Recording.RepsInReserve) -> SetLabel {
            SetLabel(exercise: exercise, weightStep: weightStep, reps: reps, rir: rir)
        }
    }
}
