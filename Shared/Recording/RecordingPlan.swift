import Foundation

// План подхода из events.csv: что было задано на каждый подход (событие set_plan).
//
// В sets.csv лежит только сделанное. Чтобы понять, был ли день облегчённым и сколько
// повторений просила программа, нужна вторая половина: её часы пишут в события
// (`WatchFlow.WorkoutGuide.planDetail`). Читают её «Прогресс» (облегчённые дни не входят
// в линию) и плановый вес после тренировки (облегчённый день план не меняет).

extension Recording {
    /// Задание на один подход, как его видели часы.
    struct SetPlan: Equatable, Sendable {
        enum Kind: String, Sendable {
            /// Подход по плану.
            case work
            case warmup
            /// Упражнение вне плана. Лишний подход упражнения из плана это `work` с тем же заданием.
            case extra
        }

        /// Номер подхода в сеансе, тот же, что в sets.csv.
        var setNumber: Int
        var kind: Kind
        var dayID: UUID
        /// Остальное есть только у подхода по плану.
        var targetReps: Int?
        var targetReserve: RepsInReserve?
        /// Вес дня: плановый, поправленный на готовность.
        var weightKg: Double?
        /// Вес по программе.
        var planWeightKg: Double?

        /// День был облегчённый, даже если снизить именно этот вес было некуда (пустой гриф).
        /// Записи, сделанные до появления ключа light, узнаются по весу.
        var isLightDay = false

        /// Готовность снизила вес этого упражнения.
        var isLight: Bool {
            guard let weightKg, let planWeightKg else { return false }
            return weightKg < planWeightKg
        }

        /// nil, если строка не разбирается. Незнакомые ключи пропускаются: новая версия
        /// часов может дописать своё, и старая запись от этого не должна стать нечитаемой.
        init?(detail: String) {
            guard let values = Recording.eventValues(detail), let number = values["set"].flatMap({ Int($0) }), number >= 1,
                  let kind = values["kind"].flatMap(Kind.init),
                  let day = values["day"].flatMap({ UUID(uuidString: $0) }) else { return nil }
            setNumber = number
            self.kind = kind
            dayID = day
            guard kind == .work else { return }
            // У подхода по плану нужны все числа: без половины из них сравнивать нечего.
            guard let reps = values["target_reps"].flatMap({ Int($0) }), reps >= 1,
                  let reserve = values["target_rir"].flatMap(RepsInReserve.init),
                  let weight = values["weight"].flatMap({ Double($0) }), weight.isFinite, weight >= 0,
                  let planWeight = values["plan_weight"].flatMap({ Double($0) }), planWeight.isFinite, planWeight >= 0
            else { return nil }
            targetReps = reps
            targetReserve = reserve
            weightKg = weight
            planWeightKg = planWeight
            isLightDay = values["light"] == "1" || isLight
        }
    }

    /// Планы подходов по номеру подхода. Неразобранные строки пропускаются. План
    /// отменённого подхода ни к чему не прикладывается: строки в sets.csv у него нет, а новый
    /// подход получает новый номер. Один номер дважды бывает только в испорченном файле,
    /// тогда верна последняя строка.
    ///
    /// План пишется в начале подхода, а упражнение можно исправить в подписи после него
    /// (событие set_exercise_changed). Тогда записан план другого упражнения, и прикладывать
    /// его нельзя: присед на 5 раз сравнивался бы с заданием жима на 10. Такому подходу
    /// достаётся план соседнего подхода того же упражнения, а без соседа плана нет.
    ///
    /// - Parameter sets: строки sets.csv этой же записи: только в них видно, какому
    ///   упражнению принадлежит план неисправленного подхода.
    static func setPlans(in events: [EventRow], sets: [SetRow] = []) -> [Int: SetPlan] {
        var written: [Int: SetPlan] = [:]
        /// С каким упражнением начат исправленный подход: план записан для него.
        var startedAs: [Int: String] = [:]
        for row in events {
            if row.event == EventKind.setPlan.rawValue, let plan = SetPlan(detail: row.detail) {
                written[plan.setNumber] = plan
            } else if row.event == EventKind.setExerciseChanged.rawValue, let values = eventValues(row.detail),
                      let number = values["set"].flatMap({ Int($0) }), let code = values["counted_as"] {
                startedAs[number] = code
            }
        }
        var plans = written
        // Разминка остаётся разминкой, какое бы упражнение ни было.
        for number in startedAs.keys where written[number]?.kind != .warmup {
            plans[number] = nil
            guard let saved = sets.first(where: { $0.setNumber == number })?.exercise else { continue }
            let donors = sets.map { (number: $0.setNumber, code: startedAs[$0.setNumber] ?? $0.exercise) }
                .filter { $0.code == saved && written[$0.number].map { $0.kind != .warmup } == true }
                .map(\.number)
            // Сначала предыдущий: цель повторений часы по ходу тренировки меняют.
            guard let donor = donors.filter({ $0 < number }).max() ?? donors.min() else { continue }
            plans[number] = written[donor]
            plans[number]?.setNumber = number
        }
        return plans
    }

    /// Пояснение события вида `set=3;kind=work`. nil, если это не пары.
    private static func eventValues(_ detail: String) -> [String: String]? {
        var values: [String: String] = [:]
        for pair in detail.split(separator: ";") {
            guard let mark = pair.firstIndex(of: "=") else { return nil }
            values[String(pair[..<mark])] = String(pair[pair.index(after: mark)...])
        }
        return values
    }
}
