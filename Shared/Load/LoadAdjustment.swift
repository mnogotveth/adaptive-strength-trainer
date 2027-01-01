import Foundation

// Корректировка веса по запасу повторений.
// После подхода пользователь одним касанием отмечает, сколько повторений оставалось
// в запасе: 0 / 1-2 / 3+. Отсюда считается вес на следующий подход и на следующую
// тренировку. Источники: docs/research/tempo-and-load.md, раздел B.
//
// Модуль не знает о готовности, темпе и формате записи: готовность приходит одним
// числом (множитель), отметку из записи приложение переводит в ReserveMark на краю.

/// Отметка запаса повторений после подхода. Чем больше rawValue, тем больше запас.
enum ReserveMark: Int, Sendable, CaseIterable {
    case zero = 0, oneOrTwo = 1, threeOrMore = 2

    // Отметка это не число, а диапазон: «1-2» значит «один или два», «3+» открыта сверху.
    // Шкала: RPE 10 = запас 0, RPE 9 = запас 1 и так далее (Zourdos 2016).

    /// Наименьший запас, повторения: 0, 1, 3.
    var minReps: Int {
        switch self {
        case .zero: 0
        case .oneOrTwo: 1
        case .threeOrMore: 3
        }
    }

    /// Наибольший запас: 0, 2, nil (не ограничен).
    var maxReps: Int? {
        switch self {
        case .zero: 0
        case .oneOrTwo: 2
        case .threeOrMore: nil
        }
    }
}

/// Числа расчёта. Все значения по умолчанию это ВЫБОР с опорой на источники,
/// уточняется в исследовательской части на реальных подходах.
struct LoadParameters: Sendable, Equatable {
    /// Доля веса на одно повторение отклонения.
    /// Выбор: 4 % (Helms 2018; по формулам Эпли и Бжицки одно повторение стоит 2,5-4 %).
    var percentPerRep = 0.04
    /// Наибольшее повышение за один совет, доля.
    /// Выбор: 10 % (верх диапазона ACSM 2009). Отметка «3+» самая грубая,
    /// поэтому большой скачок по ней опасен.
    var maxIncrease = 0.10
    /// Шаг сетки, кг. Выбор: 2,5 кг (по блину 1,25 кг с каждой стороны).
    var plateStep = 2.5
    /// Пустой гриф, кг: нижняя граница и начало сетки. Выбор: 20 кг (олимпийский гриф).
    var barWeight = 20.0
    /// Сколько повторений нехватки прощается для следующей тренировки.
    /// Выбор: 2 (Helms 2018: после тяжёлого подхода вес на неделю не снижали,
    /// только не повышали; между тренировками человек восстанавливается).
    var workoutDeficitAllowance = 2
    /// Менять ли вес. false у упражнений со своим весом: записан только добавленный груз,
    /// а настоящая нагрузка включает неизвестную долю тела, поэтому процент от груза ничего
    /// не значит. Тогда меняется только цель повторений.
    var changesWeight = true

    static let standard = LoadParameters()

    /// Всё конечно; percentPerRep > 0; maxIncrease > 0; plateStep > 0; barWeight ≥ 0;
    /// workoutDeficitAllowance ≥ 0.
    var isValid: Bool {
        percentPerRep.isFinite && percentPerRep > 0
            && maxIncrease.isFinite && maxIncrease > 0
            && plateStep.isFinite && plateStep > 0
            && barWeight.isFinite && barWeight >= 0
            && workoutDeficitAllowance >= 0
    }

    // Границы разумного ввода: защита от опечаток, а ещё гарантия,
    // что сложение повторений не переполнит Int.
    static let maxWeight = 1000.0   // кг
    static let maxReps = 1000
}

/// Итог одного подхода, переведённый на краю приложения.
struct LoadSetResult: Sendable, Equatable {
    /// Вес на штанге, кг.
    var weight: Double
    /// Заданные повторения из программы.
    var targetReps: Int
    /// Сделанные повторения (после правки колёсиком).
    var actualReps: Int
    /// Отметка пользователя после подхода.
    var reserve: ReserveMark
    /// Запас, который задаёт программа. Выбор по умолчанию: «1-2».
    var targetReserve: ReserveMark = .oneOrTwo

    /// weight конечен, barWeight ≤ weight ≤ maxWeight; 1 ≤ targetReps ≤ maxReps;
    /// 0 ≤ actualReps ≤ maxReps. Ноль сделанных повторений это верный ввод:
    /// штангу не удалось поднять ни разу. Вес меньше грифа это ошибка ввода
    /// или параметра: по такому подходу советовать нельзя.
    func isValid(_ parameters: LoadParameters) -> Bool {
        weight.isFinite
            && weight >= parameters.barWeight && weight <= LoadParameters.maxWeight
            && targetReps >= 1 && targetReps <= LoadParameters.maxReps
            && actualReps >= 0 && actualReps <= LoadParameters.maxReps
    }
}

/// Почему дан такой совет.
enum LoadReason: String, Sendable, CaseIterable {
    /// Запас совпал с целью.
    case onTarget
    /// Запас больше цели: было легко.
    case easier
    /// Запас меньше цели, но все повторения сделаны.
    case harder
    /// Запас меньше цели и повторения недоделаны.
    case missedReps
    /// Повторения недоделаны, а отмечен запас «3+»: одно противоречит другому. Остановился
    /// раньше или ошибся отметкой, мы не знаем, поэтому вес не трогаем и просим проверить.
    case unclear
}

/// Что делать. Выводится из чисел совета, а не задаётся отдельно.
enum LoadAction: String, Sendable, CaseIterable {
    case keep, raiseWeight, lowerWeight, raiseReps, lowerReps
}

struct LoadAdvice: Sendable, Equatable {
    /// Вес подхода, приведённый к сетке (W0), кг.
    let baseWeight: Double
    /// Рекомендованный вес без готовности, кг, на сетке. Его приложение хранит в программе.
    let planWeight: Double
    /// Вес на штангу, кг. Для следующего подхода равен planWeight.
    let weight: Double
    /// Рекомендованная цель повторений: n, n + 1 или n − 1, а если вес не меняется
    /// (`changesWeight`), то n + 1 или n + e. Не меньше 1.
    let repTarget: Int
    /// Цель повторений, от которой отсчитан совет.
    let targetReps: Int
    /// Отклонение e, повторения: больше нуля это «легко», меньше нуля это «тяжело».
    let repDeviation: Int
    /// Недоделанные повторения k.
    let missedReps: Int
    /// Доля изменения веса Δ до округления.
    let relativeChange: Double
    let reason: LoadReason
    let action: LoadAction
    /// Советовали ли вес. false: только повторения, и тексты о весе молчат.
    let changesWeight: Bool
    /// Номер подхода во входном массиве, по которому судили; nil для nextSet.
    let setIndex: Int?
}

enum LoadAdjuster {
    /// Отклонение e в повторениях. Вход не проверяет: вызывать для верного подхода.
    ///
    /// Идея: с этим весом человек МОГ сделать «сделано + запас» повторений, а ДОЛЖЕН
    /// был мочь «задано + целевой запас». Оба числа это диапазоны, потому что отметка
    /// это диапазон. Пока диапазоны пересекаются, вес считается верным (e = 0).
    /// Иначе e это зазор между ними: насколько человек заведомо мог больше или меньше.
    /// При отметке «0» получается протокол Helms 2018: задано 5, сделано 4 даёт
    /// e = 4 − (5 + 1) = −2, то есть −8 % веса, как в статье.
    static func repDeviation(_ set: LoadSetResult) -> Int {
        let couldLow = set.actualReps + set.reserve.minReps
        let goalLow = set.targetReps + set.targetReserve.minReps
        if let goalHigh = set.targetReserve.maxReps.map({ set.targetReps + $0 }), couldLow > goalHigh,
           // Заданное не сделано: что бы ни стояло в отметке, добавлять вес рано.
           set.actualReps >= set.targetReps {
            return couldLow - goalHigh
        }
        if let couldHigh = set.reserve.maxReps.map({ set.actualReps + $0 }), couldHigh < goalLow {
            return couldHigh - goalLow
        }
        return 0
    }

    /// Совет на следующий подход. nil, если подход неверен.
    static func nextSet(after set: LoadSetResult,
                        parameters: LoadParameters = .standard) -> LoadAdvice? {
        precondition(parameters.isValid, "LoadAdjuster: неверные параметры")
        guard set.isValid(parameters) else { return nil }
        let deviation = repDeviation(set)
        return advice(for: set, deviation: deviation, correction: deviation,
                      readinessMultiplier: 1, setIndex: nil, parameters: parameters)
    }

    /// Совет на следующую тренировку по рабочим подходам одного упражнения
    /// (в порядке выполнения). nil, если верных подходов нет или множитель не конечен или ≤ 0.
    ///
    /// Судим по ПОСЛЕДНЕМУ верному подходу: в течение тренировки вес уже правился
    /// после каждого подхода, и последний несёт итог этой подстройки; он сделан на
    /// усталости, поэтому оценка осторожная; так же устроен APRE.
    ///
    /// Небольшая нехватка (workoutDeficitAllowance повторений) прощается: до следующей
    /// тренировки человек восстановится.
    ///
    /// readinessMultiplier это множитель готовности на день следующей тренировки.
    /// Он меняет только weight, плановый вес planWeight от него не зависит:
    /// плохой день не должен портить программу.
    ///
    /// ПРАВИЛО ДЛЯ ВЫЗЫВАЮЩЕГО КОДА: если прошедшая тренировка сама шла со сниженным
    /// по готовности весом, эту функцию не вызывать и оставить прежний плановый вес.
    /// Лёгкий день кажется лёгким не потому, что человек стал сильнее.
    /// Правило выполняет `PlanUpdate`, через него и меняется программа.
    static func nextWorkout(sets: [LoadSetResult], readinessMultiplier: Double = 1.0,
                            parameters: LoadParameters = .standard) -> LoadAdvice? {
        precondition(parameters.isValid, "LoadAdjuster: неверные параметры")
        guard readinessMultiplier.isFinite, readinessMultiplier > 0 else { return nil }
        guard let index = sets.lastIndex(where: { $0.isValid(parameters) }) else { return nil }
        let set = sets[index]
        let deviation = repDeviation(set)
        // Нехватка в пределах прощённой не считается, сверх неё считается только остаток.
        let correction = deviation > 0 ? deviation : min(0, deviation + parameters.workoutDeficitAllowance)
        return advice(for: set, deviation: deviation, correction: correction,
                      readinessMultiplier: readinessMultiplier, setIndex: index,
                      parameters: parameters)
    }

    /// Вес на день по сохранённому плановому весу. nil, если planWeight не конечен,
    /// меньше грифа или больше maxWeight, либо множитель не конечен или ≤ 0.
    ///
    /// Множитель применяется к уже округлённому плановому весу: утром приложение знает
    /// только сохранённый план и новый множитель, и ответ обязан совпасть с тем,
    /// что nextWorkout выдал сразу после тренировки. Множитель больше 1 считается
    /// как 1: готовность только облегчает.
    static func readinessWeight(planWeight: Double, multiplier: Double,
                                parameters: LoadParameters = .standard) -> Double? {
        precondition(parameters.isValid, "LoadAdjuster: неверные параметры")
        guard planWeight.isFinite, planWeight >= parameters.barWeight,
              planWeight <= LoadParameters.maxWeight,
              multiplier.isFinite, multiplier > 0 else { return nil }
        let plan = LoadGrid.nearest(planWeight, parameters: parameters)
        return LoadGrid.nearest(plan * min(multiplier, 1), parameters: parameters)
    }

    /// Общая часть: от поправки в повторениях к весу на сетке, цели, причине и действию.
    /// - Parameter correction: на сколько повторений поправить. Для следующего подхода это
    ///   само отклонение, для следующей тренировки отклонение без прощённой нехватки.
    private static func advice(for set: LoadSetResult, deviation: Int, correction: Int,
                               readinessMultiplier: Double, setIndex: Int?,
                               parameters: LoadParameters) -> LoadAdvice {
        // Вверх не больше maxIncrease, вниз без ограничения: снизу держит только гриф.
        // Ноль записан явно, чтобы не получить −0.0.
        let relativeChange: Double = if !parameters.changesWeight || correction == 0 {
            0
        } else {
            min(parameters.percentPerRep * Double(correction), parameters.maxIncrease)
        }
        let missed = max(0, set.targetReps - set.actualReps)
        // Вес могли ввести не по сетке: считаем от ближайшей ступени.
        let baseStep = LoadGrid.nearestStep(set.weight, parameters: parameters)
        let baseWeight = LoadGrid.weight(atStep: baseStep, parameters: parameters)

        var step = baseStep
        if relativeChange != 0 {
            let exact = baseWeight * (1 + relativeChange)
            if relativeChange < 0 && missed > 0 {
                // Повторения недоделаны: безопасность важнее точности. Вес не тяжелее
                // расчётного (округление вниз) и минимум на ступень легче. На грифе
                // снижать некуда, тогда ниже уменьшится цель повторений.
                step = max(0, min(LoadGrid.floorStep(exact, parameters: parameters), baseStep - 1))
            } else {
                step = LoadGrid.nearestStep(exact, parameters: parameters)
                // Ближайшая ступень может перескочить предел повышения (22,5 кг: +10 % это
                // 24,75, ближайшая 25 это уже +11 %). Тогда на ступень ниже. Одной хватает:
                // ближайшая не дальше половины ступени от расчётного веса.
                let limit = baseWeight * (1 + parameters.maxIncrease)
                    + LoadGrid.tolerance * parameters.plateStep
                if LoadGrid.weight(atStep: step, parameters: parameters) > limit {
                    step -= 1
                }
            }
        }

        // Изменение меньше половины ступени вес не меняет. Чтобы совет не пропал,
        // меняется цель повторений: одно повторение стоит примерно столько же, сколько
        // ступень на лёгких весах (2,5-4 % веса).
        var repTarget = set.targetReps
        if !parameters.changesWeight {
            // Вес не трогаем, вся поправка в повторениях. Вверх только на одно: отметка «3+»
            // открыта сверху. Вниз на всё отклонение: проценты не нужны, оно уже в повторениях.
            repTarget = max(1, set.targetReps + min(correction, 1))
        } else if step == baseStep {
            if relativeChange > 0 {
                repTarget = set.targetReps + 1
            } else if relativeChange < 0 {
                repTarget = max(1, set.targetReps - 1)
            }
        }

        let reason: LoadReason = if deviation > 0 {
            .easier
        } else if deviation == 0 {
            missed > 0 && set.reserve == .threeOrMore ? .unclear : .onTarget
        } else if missed > 0 {
            .missedReps
        } else {
            .harder
        }

        let action: LoadAction = if step > baseStep {
            .raiseWeight
        } else if step < baseStep {
            .lowerWeight
        } else if repTarget > set.targetReps {
            .raiseReps
        } else if repTarget < set.targetReps {
            .lowerReps
        } else {
            .keep
        }

        let planWeight = LoadGrid.weight(atStep: step, parameters: parameters)
        // Готовность: к плановому весу на сетке, снова на сетку, не легче грифа.
        let weight = readinessMultiplier < 1
            ? LoadGrid.nearest(planWeight * readinessMultiplier, parameters: parameters)
            : planWeight

        return LoadAdvice(baseWeight: baseWeight, planWeight: planWeight, weight: weight,
                          repTarget: repTarget, targetReps: set.targetReps, repDeviation: deviation, missedReps: missed,
                          relativeChange: relativeChange, reason: reason, action: action,
                          changesWeight: parameters.changesWeight, setIndex: setIndex)
    }
}
