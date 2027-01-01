import Foundation

// Отчёт: сначала все расчёты (`ResearchResults`), потом только оформление готовых итогов.

struct ResearchResults: Sendable {
    let dataset: ResearchDataset
    let reserveRows: [ReserveRow]
    let reserveVerdicts: [ReserveVerdict]
    let reserve: ReserveOutcome
    let readinessTable: ReadinessTable
    let readiness: ReadinessLinkOutcome
    let counting: CountingTable
    let permutations: Int

    /// Зёрна разные: новый подход в одной теме не должен менять случайные числа другой.
    static let reserveSeed: UInt64 = 122
    static let readinessSeed: UInt64 = 123

    init(_ dataset: ResearchDataset, permutations: Int = 1999) {
        self.dataset = dataset
        self.permutations = permutations
        (reserveRows, reserveVerdicts) = ReserveAnalysis.select(dataset.sessions)
        reserve = ReserveAnalysis.analyze(reserveRows, permutations: permutations, seed: Self.reserveSeed)
        readinessTable = ReadinessAnalysis.table(dataset.sessions)
        readiness = ReadinessAnalysis.analyze(readinessTable, permutations: permutations, seed: Self.readinessSeed)
        counting = CountingTable(dataset.sessions)
    }
}

enum ResearchReport {
    static let syntheticMark = "СИНТЕТИЧЕСКИЕ ДАННЫЕ, не результат исследования"

    // MARK: - Числа

    /// В тексте дробная часть через запятую, в CSV через точку.
    private static func number(_ value: Double, _ decimals: Int = 2) -> String {
        Recording.formatFixed(value, decimals: decimals).replacingOccurrences(of: ".", with: ",")
    }

    private static func percent(_ value: Double) -> String { number(value * 100, 1) + " %" }

    private static func name(_ code: String) -> String { Exercise(rawValue: code)?.displayName ?? code }

    private static func zoneName(_ zone: ReadinessZone?) -> String {
        switch zone {
        case .green: "зелёная"
        case .yellow: "жёлтая"
        case .red: "красная"
        case nil: "без зоны"
        }
    }

    /// Причины со счётом в порядке проверки. Сумма вошедших и исключённых обязана сойтись.
    private static func tally(_ title: String, total: Int, included: Int, reasons: [(String, Int)]) -> [String] {
        precondition(included + reasons.reduce(0) { $0 + $1.1 } == total, "Счёт исключённых не сошёлся: \(title)")
        return ["### \(title)", "", "Всего \(total), вошло \(included)."]
            + reasons.filter { $0.1 > 0 }.map { "- \($0.0): \($0.1)" } + [""]
    }

    private static func shortage(_ requirements: [Requirement]) -> [String] {
        ["**Данных мало.** Расчёта нет, пока не выполнены все условия:", ""] + requirements.map {
            let decimals = $0.have == $0.have.rounded() ? 0 : 2
            return "- \($0.name): есть \(number($0.have, decimals)) из \(number($0.need, 0))"
                + ($0.met ? "" : " (мало)")
        } + [""]
    }

    // MARK: - report.md

    static func markdown(_ results: ResearchResults, version: String, synthetic: Bool) -> String {
        var out: [String] = synthetic ? [syntheticMark, ""] : []
        out += ["# Расчёты для исследовательской части", ""]
        out += readSection(results)
        out += reserveSection(results)
        out += readinessSection(results)
        out += countingSection(results)
        out += excludedSection(results)
        out += rulesSection()
        out += ["## Повторяемость", "",
                "Зерно темы 1: \(ResearchResults.reserveSeed), темы 2: \(ResearchResults.readinessSeed). "
                    + "Перестановок: \(results.permutations). Версия кода: \(version).", ""]
        return out.joined(separator: "\n")
    }

    private static func readSection(_ results: ResearchResults) -> [String] {
        let dataset = results.dataset
        let sessions = dataset.sessions
        var out = ["## Что прочитано и чего не хватает", "",
                   "Записей вошло: \(sessions.count), исключено целиком: \(dataset.excluded.count).",
                   "Без целого events.csv: \(sessions.filter { !$0.hasEvents }.count), "
                       + "без motion.csv: \(sessions.filter { !$0.hasMotion }.count), "
                       + "без heart_rate.csv: \(sessions.filter { !$0.hasHeartRate }.count)."]
        let gaps = sessions.flatMap(\.pulseGaps).sorted()
        if !gaps.isEmpty {
            let median = (gaps[(gaps.count - 1) / 2] + gaps[gaps.count / 2]) / 2
            out.append("Медианный промежуток между замерами пульса: \(number(median, 1)) с.")
        }
        let versions = Set(sessions.map { $0.appVersion ?? "неизвестна" }).sorted()
        if !versions.isEmpty {
            out.append("Версии приложения в записях: \(versions.joined(separator: ", "))."
                + (versions.count > 1 ? " Счётчик между версиями мог измениться." : ""))
        }
        out += dataset.excluded.map { "- исключена \($0.folder): \($0.reason)" }
        out += dataset.excludeProblems.map { "- exclude.txt: \($0)" }
        out += dataset.archives.map { "- архив не распакован: \($0)" }
        return out + [""]
    }

    private static func reserveSection(_ results: ResearchResults) -> [String] {
        var out = ["## Тема 1. Запас повторений по темпу и пульсу", ""]
        let included = results.reserveVerdicts.filter { $0.rowIndex != nil }
        let plans = included.map { results.dataset.sessions[$0.sessionIndex].sets[$0.setIndex].plan }
        out += ["Подходов в расчёте: \(included.count). Из них в облегчённый день: "
            + "\(plans.filter { $0?.isLightDay == true }.count), без плана: \(plans.filter { $0 == nil }.count).", ""]
        switch results.reserve {
        case .insufficient(let requirements):
            out += shortage(requirements)
        case .notConverged:
            out += ["**Расчёт не сошёлся.** Чисел нет.", ""]
        case .computed(let result):
            out += ["**Вывод: \(ReserveAnalysis.conclusion(result)).**", "",
                    "Доля угаданных подходов: \(percent(result.accuracy)). Базовое угадывание (всегда самый "
                        + "частый класс): \(percent(result.baseline)). p = \(number(result.pValue, 4)) "
                        + "(\(result.permutations) перестановок отметок внутри тренировки).", "",
                    "Для справки, в выводе не участвует:", "",
                    "- правило приложения без обучения: \(percent(result.ruleAccuracy))",
                    "- модель только по темпу: \(result.tempoOnlyAccuracy.map(percent) ?? "расчёт не сошёлся")",
                    "- модель только по пульсу: \(result.pulseOnlyAccuracy.map(percent) ?? "расчёт не сошёлся")",
                    "- средняя ошибка в классах: \(number(result.meanClassError))", "",
                    "| Отмечено | предсказано «0» | «1-2» | «3+» | угадано |", "|---|---|---|---|---|"]
            for (label, title) in ["«0»", "«1-2»", "«3+»"].enumerated() {
                let row = result.confusion[label]
                let total = row.reduce(0, +)
                out.append("| \(title) | \(row[0]) | \(row[1]) | \(row[2]) | "
                    + "\(total > 0 ? percent(Double(row[label]) / Double(total)) : "") |")
            }
            out.append("")
        }
        return out
    }

    private static func readinessSection(_ results: ResearchResults) -> [String] {
        var out = ["## Тема 2. Готовность и результат тренировки", ""]
        switch results.readiness {
        case .insufficient(let requirements):
            out += shortage(requirements)
        case .notConverged:
            out += ["**Расчёт не сошёлся:** один из рядов постоянен. Чисел нет.", ""]
        case .computed(let result):
            let interval = result.interval.map { "от \(number($0.lowerBound)) до \(number($0.upperBound))" }
                ?? "не считается"
            out += ["**Вывод: \(ReadinessAnalysis.conclusion(result)).**", "",
                    "Тренировок: \(result.count). Корреляция Спирмена ρ = \(number(result.rho)), "
                        + "p = \(number(result.pValue, 4)) (\(result.permutations) перестановок). "
                        + "Интервал 95 %: \(interval); независимых наблюдений около "
                        + "\(number(result.effectiveCount, 1)).", "",
                    "Это наблюдение за одним человеком, а не опыт: направление причины оно не показывает.", "",
                    "| Зона | тренировок | средний итог дня, % от своей линии |", "|---|---|---|"]
            let included = results.readinessTable.included
            for zone: ReadinessZone? in [.green, .yellow, .red, nil] {
                let own = included.filter { $0.zone == zone }.compactMap(\.result)
                if own.isEmpty { continue }
                out.append("| \(zoneName(zone)) | \(own.count) | \(number(own.reduce(0, +) / Double(own.count))) |")
            }
            out.append("")
        }
        out += ["При 20 тренировках связь отличима от случайной только при |ρ| около 0,44 и больше, "
            + "при 40 около 0,32 (прогон на синтетике).", ""]
        return out
    }

    private static func countingSection(_ results: ResearchResults) -> [String] {
        var out = ["## Точность счёта повторений", "",
                   "| Упражнение | подходов | насчитано | подтверждено | совпало точно | средняя ошибка | без знака |",
                   "|---|---|---|---|---|---|---|"]
        for line in results.counting.lines {
            out.append("| \(name(line.exercise)) | \(line.sets) | \(line.counted) | \(line.confirmed) | "
                + "\(line.exact) (\(percent(Double(line.exact) / Double(line.sets)))) | "
                + "\(number(line.meanError)) | \(number(line.meanAbsoluteError)) |")
        }
        if results.counting.lines.isEmpty { out += ["", "Подходящих подходов нет."] }
        return out + ["", CountingTable.warning, ""]
    }

    private static func excludedSection(_ results: ResearchResults) -> [String] {
        var out = ["## Исключённые по причинам", ""]
        let verdicts = results.reserveVerdicts
        out += tally("Тема 1, подходы", total: verdicts.count, included: results.reserveRows.count,
                     reasons: ReserveExclusion.allCases.map { reason in
                         (reason.rawValue, verdicts.filter { $0.exclusion == reason }.count)
                     })
        let table = results.readinessTable
        out += tally("Тема 2, тренировки", total: table.workouts.count, included: table.included.count,
                     reasons: WorkoutExclusion.allCases.map { reason in
                         (reason.rawValue, table.workouts.filter { $0.exclusion == reason }.count)
                     })
        out += tally("Тема 2, упражнения в тренировках", total: table.units.count,
                     included: table.units.filter { $0.exclusion == nil }.count,
                     reasons: ExerciseExclusion.allCases.map { reason in
                         (reason.rawValue, table.units.filter { $0.exclusion == reason }.count)
                     })
        let counting = results.counting
        out += tally("Таблица счёта, подходы", total: counting.total,
                     included: counting.lines.reduce(0) { $0 + $1.sets },
                     reasons: CountingTable.Exclusion.allCases.map { ($0.rawValue, counting.excluded[$0] ?? 0) })
        return out
    }

    private static func rulesSection() -> [String] {
        ["## Правила и ограничения", "",
         "Правила и пороги заданы до сбора данных.", "",
         "- Тема 1: порядковая логистическая регрессия по двум признакам, проверка по очереди на каждой "
             + "тренировке, убранной целиком. Минимум: 8 тренировок, по 5 подходов каждой отметки из 3 тренировок, "
             + "5 тренировок с разными отметками, m не меньше 30.",
         "- Тема 2: первый рабочий подход упражнения с непониженным весом, формула Эпли в логарифме, "
             + "минус линия роста. Минимум 20 тренировок.",
         "- Один участник: выводы не переносятся на других людей.",
         "- Запас повторений это самооценка, ошибка около одного повторения.",
         "- К концу тренировки растут и усталость, и пульс, и замедление: найденная связь может отчасти "
             + "быть «номером подхода».",
         "- Зону готовности человек видит заранее и может ждать плохого дня.", ""]
    }

    // MARK: - CSV

    private static func date(_ session: ResearchSession) -> String {
        // Первые 10 знаков ISO 8601 это местная дата.
        String(Recording.iso8601String(session.start, timeZone: session.timeZone).prefix(10))
    }

    static func setsCSV(_ results: ResearchResults) -> String {
        var text = Recording.csvLine(["record", "date", "set", "exercise", "weight_kg", "reps_counted", "reps_actual",
                                      "rir", "light_day", "slowdown", "pulse_rise", "predicted_rir", "excluded"])
        var predictions: [Int: Int] = [:]
        if case .computed(let result) = results.reserve { predictions = result.predictions }
        for verdict in results.reserveVerdicts {
            let session = results.dataset.sessions[verdict.sessionIndex]
            let set = session.sets[verdict.setIndex]
            var slowdown: Double?
            if case .tempo(let tempo, _) = set.motion { slowdown = tempo.lastTwoMeanSlowdown }
            let predicted = verdict.rowIndex.flatMap { predictions[$0] }
            text += Recording.csvLine([
                session.folder, date(session), String(set.row.setNumber), set.row.exercise,
                Recording.formatFixed(set.row.weightKg, decimals: 2),
                set.row.repsCounted.map(String.init) ?? "", set.row.repsActual.map(String.init) ?? "",
                set.row.rir?.rawValue ?? "", set.plan.map { $0.isLightDay ? "1" : "0" } ?? "",
                Recording.formatFixed(slowdown, decimals: 4), Recording.formatFixed(set.pulseRise, decimals: 1),
                predicted.map { Recording.RepsInReserve.allCases[$0].rawValue } ?? "",
                verdict.exclusion?.rawValue ?? "",
            ])
        }
        return text
    }

    static func workoutsCSV(_ results: ResearchResults) -> String {
        var text = Recording.csvLine(["record", "date", "hrv_sd", "zone", "day_result", "exercises", "excluded"])
        for workout in results.readinessTable.workouts {
            let session = results.dataset.sessions[workout.sessionIndex]
            text += Recording.csvLine([
                session.folder, date(session), Recording.formatFixed(workout.readiness, decimals: 2),
                workout.zone?.code ?? "", Recording.formatFixed(workout.result, decimals: 3),
                workout.exclusion == nil ? String(workout.exercises) : "", workout.exclusion?.rawValue ?? "",
            ])
        }
        return text
    }
}
