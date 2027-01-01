import Foundation

// Плановый вес после тренировки: подходы сегодня меняют план завтра
// (docs/defense/plan-update.md).
// Чистая функция от программы, журнала и записей. Сколько прибавить или снять, решает
// `LoadAdjuster.nextWorkout`, здесь только правила: когда его спрашивать и как ответ
// ложится в программу.

struct PlanUpdate: Sendable, Equatable {
    var program: TrainingProgram
    var journal: PlanUpdateJournal

    /// На сколько повторений план уходит выше исходных. Выбор: 2. Третье повышение
    /// становится ступенью веса: три повторения по 4 % это 12 %, а ступень с пустого
    /// грифа (с 20 на 22,5 кг) это 12,5 %, то есть примерно та же прибавка.
    static let extraReps = 2

    // MARK: - Записи

    /// Учитывает новые записи по порядку начала, каждую один раз.
    /// - Parameter journal: nil, если журнала ещё нет. Тогда он только заводится.
    static func apply(_ records: [Recording.SessionOverview], to program: TrainingProgram,
                      journal: PlanUpdateJournal?, now: Date) -> PlanUpdate {
        guard let journal else {
            return PlanUpdate(program: program, journal: .start(records: records, now: now))
        }
        var update = PlanUpdate(program: program, journal: journal)
        let known = Set(journal.processed)
        let new = records.filter { !known.contains($0.folderName) }
            .compactMap { record in record.startDate.map { (start: $0, record: record) } }
            .sorted { ($0.start, $0.record.folderName) < ($1.start, $1.record.folderName) }
        // Прежний блок держится, пока новой тренировки нет. Несколько тренировок, пришедших
        // разом, показываются вместе: первую из них человек ещё не видел.
        var changes: [PlanChange]?
        for (start, record) in new {
            // Старая запись догнала новую: план уже учёл более свежие подходы.
            if start <= update.journal.processedUntil {
                update.journal.processed.append(record.folderName)
                continue
            }
            // Файлы ещё едут: запись дождётся своей очереди неучтённой.
            guard isReady(record) else { continue }
            update.journal.processed.append(record.folderName)
            // Пустая запись не тренировка: ни блок, ни порядок она не сдвигает.
            guard CompletedSession(record) != nil else { continue }
            // Часы с убежавшей вперёд датой иначе закрыли бы план до этой даты.
            update.journal.processedUntil = max(update.journal.processedUntil, min(start, now))
            changes = update.adjust(by: record, changes: changes ?? [])
        }
        if let changes { update.journal.changes = changes }
        return update
    }

    /// Подходы и задания пришли целиком. Большой motion.csv ждать незачем: он плану не нужен.
    static func isReady(_ record: Recording.SessionOverview) -> Bool {
        let needed = [Recording.FileName.sets, Recording.FileName.events]
        let damaged = (record.completeness?.missing ?? []) + (record.completeness?.sizeMismatches.map(\.name) ?? [])
        return record.startDate != nil && record.sets != nil
            && needed.allSatisfy { record.files[$0] != nil && !damaged.contains($0) }
            // Битый журнал событий выглядел бы как свободная тренировка без плана.
            && !record.problems.contains { $0.hasPrefix(Recording.FileName.events) }
    }

    private typealias WorkSet = (row: Recording.SetRow, plan: Recording.SetPlan)

    /// Меняет программу по одной записи и возвращает изменения вместе с прежними.
    private mutating func adjust(by record: Recording.SessionOverview, changes: [PlanChange]) -> [PlanChange] {
        // Лёгкий день кажется лёгким не потому, что человек стал сильнее. Готовность общая
        // на день, поэтому хватает одной отметки: пустой гриф и свой вес снижать некуда,
        // но и по ним в такой день о силе судить нельзя.
        guard !record.plans.values.contains(where: \.isLightDay) else { return changes }
        let work: [WorkSet] = (record.sets ?? []).compactMap { row in
            record.plans[row.setNumber].flatMap { $0.kind == .work ? (row, $0) : nil }
        }
        var changes = changes
        for day in program.days.indices {
            for index in program.days[day].exercises.indices {
                let item = program.days[day].exercises[index]
                let sets = work.filter { $0.plan.dayID == program.days[day].id && $0.row.exercise == item.exercise.code }
                guard let change = Self.change(of: item, baseReps: journal.baseReps(of: item), after: sets) else { continue }
                program.days[day].exercises[index].load = change.new
                if item.exercise.loadParameters.changesWeight {
                    journal.setBaseReps(change.baseReps, for: program.days[day].exercises[index])
                }
                changes.removeAll { $0.id == item.id }
                changes.append(change)
            }
        }
        return changes
    }

    /// Подход, переведённый для расчёта.
    private struct JudgedSet {
        var plan: Recording.SetPlan
        var result: LoadSetResult
        /// Часы снизили цель повторений ниже программной, и программную подход не показал.
        var isCut = false

        init?(_ set: WorkSet, item: PlannedExercise) {
            guard let weight = set.row.weightKg, let reps = set.row.repsActual, let rir = set.row.rir else { return nil }
            plan = set.plan
            // Цель из программы, а не та, что часы подняли по ходу: за тренировку план
            // получает одну прибавку, сколько бы подходов подряд ни было легко.
            result = LoadSetResult(weight: weight, targetReps: item.reps, actualReps: reps,
                                   reserve: ReserveMark(rir), targetReserve: item.targetReserve)
            // Цель часы и снижают. Сделано 6 из заданных часами 6 при программе 8: человек
            // выполнил просьбу, и двух повторений ему не хватило не по своей вине. Снятое
            // часами засчитывается, но не больше цели: сделанное сверх сниженной не «легко».
            if let asked = plan.targetReps, asked < item.reps, reps < item.reps, LoadAdjuster.repDeviation(result) < 0 {
                isCut = true
                result.actualReps = min(item.reps, reps + item.reps - asked)
            }
        }
    }

    /// Новые числа упражнения или nil, если план остаётся прежним.
    private static func change(of item: PlannedExercise, baseReps: Int, after sets: [WorkSet]) -> PlanChange? {
        // Подписанные подходы, не больше заданного числа: лишний подход «добить полегче»
        // о рабочем весе ничего не говорит.
        let results = sets.compactMap { JudgedSet($0, item: item) }.prefix(item.sets)
        // Часы работали по другим числам: пользователь уже поправил план сам, и его правка
        // главнее. Цель сверяется по первому подходу, дальше её могли сдвинуть часы.
        guard let first = results.first?.plan, first.targetReps == item.reps,
              first.targetReserve.map({ ReserveMark($0) }) == item.targetReserve,
              results.allSatisfy({ $0.plan.planWeightKg == item.planWeightKg }) else { return nil }
        let parameters = item.exercise.loadParameters
        guard var advice = LoadAdjuster.nextWorkout(sets: results.map(\.result), parameters: parameters),
              let judged = advice.setIndex else { return nil }

        let old = item.load
        var new = old
        let last = results[judged]
        if last.isCut, !parameters.changesWeight || item.exercise.nearestPlanWeight(advice.planWeight) == old.weightKg {
            // Вес прежний, а цель часы снизили, и до конца она не вернулась.
            guard let cut = cutAdvice(last: advice, before: results[..<judged], item: item) else { return nil }
            advice = cut
            // Минус одно повторение, сколько бы подходов подряд часы ни снижали: иначе план
            // зависел бы от числа подходов. Больше только за настоящую нехватку.
            new.reps = min(item.reps - 1, cut.repTarget)
        } else if parameters.changesWeight {
            new.weightKg = item.exercise.nearestPlanWeight(advice.planWeight)
            new.reps = min(item.reps, advice.repTarget)
            if new.weightKg > old.weightKg {
                new.reps = min(new.reps, baseReps)
            } else if new.weightKg == old.weightKg, advice.repTarget > item.reps {
                if advice.repTarget <= min(baseReps + extraReps, PlanLimits.reps.upperBound) {
                    new.reps = advice.repTarget
                } else {
                    // На верху колёсика ступени выше нет, и план просто остаётся прежним.
                    let next = item.exercise.nearestPlanWeight(old.weightKg + parameters.plateStep)
                    if next > old.weightKg { new = PlanLoad(weightKg: next, reps: baseReps) }
                }
            }
        } else {
            // Груз остаётся за пользователем. Сделано с другим грузом: «легко» с меньшим
            // и «тяжело» с большим о плане ничего не говорят.
            let reps = min(advice.repTarget, PlanLimits.reps.upperBound)
            if reps > item.reps ? last.result.weight >= old.weightKg : last.result.weight <= old.weightKg { new.reps = reps }
        }

        let isRaised = new.weightKg > old.weightKg || (new.weightKg == old.weightKg && new.reps > old.reps)
        // Сделано меньше подходов, чем задано, или последний подход не показал программных
        // повторений: повышать рано.
        guard new != old, !isRaised || (results.count == item.sets && !last.isCut) else { return nil }
        let reason: PlanChange.Reason = switch advice.reason {
        case .easier where isRaised: .easier
        case .harder where !isRaised: .harder
        case .missedReps where !isRaised: .missedReps
        case .easier, .harder, .missedReps, .onTarget, .unclear: .lastSet
        }
        return PlanChange(id: item.id, old: old, new: new, baseReps: baseReps, reason: reason,
                          missedReps: reason == .missedReps ? advice.missedReps : 0)
    }

    /// Совет, если часы снизили цель повторений. Судит последний подход с целью программы:
    /// после него цель и упала, в нём причина и настоящая нехватка. Последний подход
    /// тренировки берётся вместо него, только если просит снять больше.
    /// nil: цель упала из-за груза тяжелее планового, и о плане это ничего не говорит.
    private static func cutAdvice(last: LoadAdvice, before sets: ArraySlice<JudgedSet>, item: PlannedExercise) -> LoadAdvice? {
        guard let full = sets.last(where: { ($0.plan.targetReps ?? 0) >= item.reps }), full.result.weight <= item.planWeightKg,
              let advice = LoadAdjuster.nextWorkout(sets: [full.result], parameters: item.exercise.loadParameters) else { return nil }
        return last.repTarget < advice.repTarget && last.baseWeight <= item.planWeightKg ? last : advice
    }

    // MARK: - Кнопки блока

    /// «Вернуть»: прежние числа на месте, записи остаются учтёнными. Что пользователь после
    /// обновления поправил сам, не трогается.
    static func revert(_ program: TrainingProgram, journal: PlanUpdateJournal) -> PlanUpdate {
        var update = PlanUpdate(program: program, journal: journal)
        for change in journal.changes {
            for day in program.days.indices {
                for index in program.days[day].exercises.indices {
                    var item = program.days[day].exercises[index]
                    guard item.id == change.id, item.load == change.new else { continue }
                    // Шаг снаряда могли сменить, и прежний вес мог выпасть из сетки.
                    item.load = PlanLoad(weightKg: item.exercise.nearestPlanWeight(change.old.weightKg), reps: change.old.reps)
                    update.program.days[day].exercises[index] = item
                    if item.exercise.loadParameters.changesWeight { update.journal.setBaseReps(change.baseReps, for: item) }
                }
            }
        }
        update.journal.changes = []
        return update
    }

    // MARK: - Запись

    /// Записывает оба файла: сначала программу, потом журнал.
    ///
    /// Порядок держит защиту от двойного изменения. Обрыв посередине оставит новую программу
    /// и старый журнал, и запись посчитается ещё раз. Но в ней стоят прежние вес и цель,
    /// в программе уже новые, а расхождение значит «план поправлен», и второй раз он не
    /// изменится. Потеряются только блок на экране и исходные повторения.
    /// Обратный порядок потерял бы само изменение: запись учтена, а программа старая.
    ///
    /// - Parameters: записывают документ и отвечают, удалось ли.
    /// - Returns: false, если записано не всё.
    @discardableResult
    func save(over program: TrainingProgram, journal: PlanUpdateJournal?,
              saveProgram: (TrainingProgram) -> Bool, saveJournal: (PlanUpdateJournal) -> Bool) -> Bool {
        if self.program != program, !saveProgram(self.program) { return false }
        return self.journal == journal || saveJournal(self.journal)
    }
}

extension PlannedExercise {
    var load: PlanLoad {
        get { PlanLoad(weightKg: planWeightKg, reps: reps) }
        set { (planWeightKg, reps) = (newValue.weightKg, newValue.reps) }
    }
}
