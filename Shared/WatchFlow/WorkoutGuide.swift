import Foundation

// Ход тренировки по плану: какое упражнение, какой подход, с каким весом.
// Чистая структура: контроллер часов держит её на главном потоке, самотест проверяет на Mac.

extension WatchFlow {
    /// Цель следующего подхода.
    struct SetTarget: Sendable, Equatable {
        /// Номер подхода в упражнении, с 1. Больше setCount у подхода сверх плана.
        var setNumber: Int
        var setCount: Int
        var reps: Int
        var reserve: ReserveMark
    }

    /// Совет по весу, каким его видит пользователь: после потолка облегчённого дня
    /// и потолка колёсика.
    struct GuideAdvice: Sendable, Equatable {
        var advice: LoadAdvice
        /// Вес, который на самом деле предложен.
        var weightKg: Double
        /// Совет был «больше», но в облегчённый день нагрузка осталась прежней.
        var isHeldByReadiness: Bool

        /// Причина для карточки следующего подхода: «+2,5 кг, было легко» или «облегчённый
        /// день», если после «3+» вес нарочно не вырос. nil, если объяснять нечего.
        var changeText: String? {
            isHeldByReadiness ? "облегчённый день" : advice.changeText(offeredWeight: weightKg)
        }

        /// Причина для экрана отдыха. Там строка есть всегда, поэтому «вес тот же» тоже объяснён.
        var restText: String {
            if let changeText { return changeText }
            // Вес уже наименьший или прибавлять к нему рано: тогда меняются повторения.
            let reps = advice.repTarget - advice.targetReps
            if reps > 0 { return "+\(reps) повт., было легко" }
            if reps < 0 { return "−\(-reps) повт., " + (advice.missedReps > 0 ? "недоделано \(advice.missedReps)" : "было тяжело") }
            if advice.reason == .unclear { return "недоделано \(advice.missedReps) при запасе 3+" }
            if advice.reason == .onTarget { return "запас в цели" }
            return advice.changesWeight ? "вес тот же" : "повторений столько же"
        }

        /// Нагрузка стала меньше: строка причины жёлтая.
        var isLowered: Bool { weightKg < advice.baseWeight || advice.repTarget < advice.targetReps }

        /// Весь совет одной строкой.
        var shortText: String {
            advice.shortText(offeredWeight: weightKg, isHeldByReadiness: isHeldByReadiness)
        }

        /// Для VoiceOver: на экране отдыха места для целого совета нет. Полный текст
        /// называет вес самого совета, поэтому годится, только если предложен именно он.
        var spokenText: String {
            weightKg == advice.planWeight && !isHeldByReadiness ? advice.text : shortText
        }
    }

    struct WorkoutGuide: Sendable, Equatable {
        /// Копия задания на момент начала тренировки: новое, пришедшее посередине,
        /// идущую тренировку не меняет. nil: свободная тренировка.
        let assignment: DayAssignment?
        /// Что можно выбрать в этой тренировке. Как и задание, посередине не меняется.
        let exercises: [TrainingExercise]
        /// Упражнение следующего подхода.
        private(set) var exercise: TrainingExercise
        /// Вес следующего подхода, шаг сетки упражнения.
        private(set) var weightStep: Int
        /// Следующий подход разминочный: в план не идёт, совета не даёт, рабочий вес не меняет.
        /// Отмечает человек: по весу не угадать, его могли снизить нарочно.
        var isWarmup = false

        /// Сделано рабочих подходов по упражнениям плана.
        private var done: [TrainingExercise: Int] = [:]
        /// Последний рабочий вес в этой тренировке.
        private var lastSteps: [TrainingExercise: Int] = [:]
        /// Повторения последнего рабочего подхода: подсказка там, где нет ни счёта, ни плана.
        private var lastReps: [TrainingExercise: Int] = [:]
        /// Совет держится у своего упражнения: можно уйти на другое и вернуться.
        private var advices: [TrainingExercise: GuideAdvice] = [:]
        /// Цель повторений, если совет её изменил.
        private var changedReps: [TrainingExercise: Int] = [:]

        /// - Parameter exercises: выбор для свободной тренировки: свои упражнения из последнего
        ///   задания годятся и без плана. По плану выбор берётся из самого задания.
        init(assignment: DayAssignment?, exercises: [TrainingExercise]? = nil) {
            self.assignment = assignment
            self.exercises = assignment?.availableExercises ?? exercises ?? TrainingExercise.base
            exercise = assignment?.exercises.first?.exercise ?? .squat
            weightStep = 0
            weightStep = weightStep(for: exercise)
        }

        /// Совет для следующего подхода.
        var advice: GuideAdvice? { isWarmup ? nil : advices[exercise] }

        /// nil: нет плана, упражнение вне плана или разминка.
        var target: SetTarget? {
            guard !isWarmup, let item = planned(exercise) else { return nil }
            return SetTarget(setNumber: done[exercise, default: 0] + 1, setCount: item.sets,
                             reps: changedReps[exercise] ?? item.reps, reserve: item.targetReserve)
        }

        /// Сделано и всего подходов плана. Лишние подходы в «сделано» не входят.
        var progress: (done: Int, total: Int)? {
            guard let assignment else { return nil }
            return (assignment.exercises.reduce(0) { $0 + min(done[$1.exercise, default: 0], $1.sets) },
                    assignment.exercises.reduce(0) { $0 + $1.sets })
        }

        var isPlanDone: Bool {
            guard let progress else { return false }
            return progress.done == progress.total
        }

        // MARK: - Выбор пользователя

        mutating func select(exercise new: TrainingExercise) {
            guard new != exercise else { return }
            exercise = new
            weightStep = weightStep(for: new)
        }

        mutating func select(weightStep new: Int) {
            guard exercise.weightGrid.isValid(step: new) else { return }
            weightStep = new
        }

        /// Вес, который предлагается для упражнения: совет, иначе последний рабочий вес
        /// этой тренировки, иначе вес из плана, иначе наименьший вес снаряда (пустой гриф).
        func weightStep(for exercise: TrainingExercise) -> Int {
            let grid = exercise.weightGrid
            if let advice = advices[exercise] { return grid.step(kg: advice.weightKg) }
            if let last = lastSteps[exercise] { return last }
            if let item = planned(exercise) { return grid.step(kg: item.weightKg) }
            return grid.startStep
        }

        /// Черновик подписи с весами отсюда. Регистратор о плане не знает и подставил бы
        /// вес прошлого подхода, в том числе разминочного. Повторения отсюда нужны, только
        /// если счётчика не было: цель подхода, без плана прошлый подход, иначе 0.
        func draft(from draft: SetDraft) -> SetDraft {
            var steps: [TrainingExercise: Int] = [:]
            for exercise in exercises { steps[exercise] = weightStep(for: exercise) }
            steps[exercise] = weightStep
            return SetDraft(setNumber: draft.setNumber, countedExercise: draft.countedExercise,
                            countedReps: draft.countedReps, lastWeightSteps: steps,
                            suggestedReps: target?.reps ?? lastReps[exercise] ?? 0)
        }

        // MARK: - Перед началом подхода

        /// Сколько отдыхать после следующего подхода. nil: после него план выполнен
        /// и отдыхать не к чему.
        func restWindow() -> RestWindow? {
            if isPlanDone { return nil }
            guard let target, let progress else { return .normal }
            if target.setNumber <= target.setCount, progress.done + 1 == progress.total { return nil }
            // Повторения плюс запас это примерно повторный максимум подхода.
            return target.reps + target.reserve.minReps <= 6 ? .heavy : .normal
        }

        /// Пояснение события set_plan. nil без плана.
        ///
        /// weight это вес дня из задания, а не поставленный на штангу (тот есть в sets.csv):
        /// по паре «вес дня, вес плана» видно облегчённый день. Пустой гриф и свой вес снизить
        /// некуда, у них веса равны и в такой день, поэтому он отмечен ещё и ключом light.
        func planDetail(setNumber: Int) -> String? {
            guard let assignment else { return nil }
            let day = assignment.dayID.uuidString
            if isWarmup { return "set=\(setNumber);kind=warmup;day=\(day)" }
            guard let target, let item = planned(exercise) else { return "set=\(setNumber);kind=extra;day=\(day)" }
            return "set=\(setNumber);kind=work;day=\(day);plan_set=\(target.setNumber);plan_sets=\(target.setCount)"
                + ";target_reps=\(target.reps);target_rir=\(target.reserve.code)"
                + ";weight=\(Recording.formatShort(item.weightKg));plan_weight=\(Recording.formatShort(item.planWeightKg))"
                + (assignment.readinessMultiplier < 1 ? ";light=1" : "")
        }

        // MARK: - После подхода

        /// Подход сохранён. Считается то упражнение, которое в подписи.
        mutating func setSaved(_ label: SetLabel) {
            if isWarmup {
                isWarmup = false
                exercise = label.exercise
                weightStep = weightStep(for: exercise)
                return
            }
            let saved = label.exercise
            lastSteps[saved] = label.weightStep
            lastReps[saved] = label.reps
            // Прошлый совет исполнен или отвергнут: дальше отталкиваемся от сделанного.
            advices[saved] = nil
            if let item = planned(saved) {
                done[saved, default: 0] += 1
                if done[saved, default: 0] < item.sets, let new = makeAdvice(for: item, after: label) {
                    advices[saved] = new
                    if !new.isHeldByReadiness { changedReps[saved] = min(new.advice.repTarget, Limits.maxReps) }
                }
            }
            exercise = nextExercise(after: saved)
            weightStep = weightStep(for: exercise)
        }

        private func nextExercise(after saved: TrainingExercise) -> TrainingExercise {
            guard let assignment, !isPlanDone else { return saved }
            if let item = planned(saved), done[saved, default: 0] < item.sets { return saved }
            return assignment.exercises.first { done[$0.exercise, default: 0] < $0.sets }?.exercise ?? saved
        }

        private func makeAdvice(for item: AssignedExercise, after label: SetLabel) -> GuideAdvice? {
            let grid = item.exercise.weightGrid
            let parameters = item.exercise.loadParameters
            let doneWeight = grid.kg(step: label.weightStep)
            let result = LoadSetResult(weight: doneWeight, targetReps: currentReps(item), actualReps: label.reps,
                                       reserve: ReserveMark(label.rir), targetReserve: item.targetReserve)
            guard let advice = LoadAdjuster.nextSet(after: result, parameters: parameters) else { return nil }
            var weight = min(advice.planWeight, grid.kg(step: grid.maxStep))
            var isHeld = false
            // Не только по весам: наименьший вес снаряда или свой вес без груза готовность
            // не снизит, но повышать нагрузку в такой день всё равно нельзя.
            if item.weightKg < item.planWeightKg || (assignment?.readinessMultiplier ?? 1) < 1 {
                // Облегчённый день кажется лёгким не потому, что человек стал сильнее:
                // «3+» вернула бы вес, который готовность только что снизила.
                weight = min(weight, max(item.weightKg, doneWeight))
                isHeld = weight == advice.baseWeight && (advice.action == .raiseWeight || advice.action == .raiseReps)
            }
            return GuideAdvice(advice: advice, weightKg: weight, isHeldByReadiness: isHeld)
        }

        private func currentReps(_ item: AssignedExercise) -> Int {
            changedReps[item.exercise] ?? item.reps
        }

        private func planned(_ exercise: TrainingExercise) -> AssignedExercise? {
            assignment?.exercises.first { $0.exercise == exercise }
        }
    }
}

extension ReserveMark {
    /// Отметка из подписи подхода в типе расчёта веса.
    init(_ rir: Recording.RepsInReserve) {
        switch rir {
        case .zero: self = .zero
        case .oneOrTwo: self = .oneOrTwo
        case .threeOrMore: self = .threeOrMore
        }
    }
}
