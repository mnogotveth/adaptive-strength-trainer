import Foundation

// Расчёты исследовательской части (Research/Analysis), постановка 122.

private typealias Synthetic = ResearchSynthetic
private let planDay = "00000000-0000-0000-0000-000000000122"

func runResearchTests(_ t: TestRunner) {
    checkStatistics(t)
    checkReserve(t)
    checkReadinessLink(t)
    checkSelection(t)
    checkReadinessStamp(t)
    checkCountingAndReport(t)
    checkFiles(t)
}

private func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }

// MARK: - Статистика

private func checkStatistics(_ t: TestRunner) {
    t.section("Исследование: статистика, ответ из формулы")
    let zeros = Array(repeating: [0.0, 0.0], count: 40)
    let labels = Array(repeating: 0, count: 10) + Array(repeating: 1, count: 20) + Array(repeating: 2, count: 10)
    if let model = OrdinalModel.fit(zeros, labels) {
        t.checkClose(model.thresholds[0], -log(3), tolerance: 1e-6, "нулевые признаки, классы 10/20/10: θ₀ = −ln 3")
        t.checkClose(model.thresholds[1], log(3), tolerance: 1e-6, "θ₁ = ln 3")
        t.check(model.weights.allSatisfy { abs($0) < 1e-6 }, "веса нулевые")
    } else {
        t.check(false, "модель на нулевых признаках сошлась")
    }

    var random = SeededRandom(seed: 7)
    var x: [[Double]] = []
    var y: [Int] = []
    let truth = OrdinalModel(thresholds: [-1, 1], weights: [-1.5, -0.8])
    for _ in 0..<3000 {
        let row = [random.gaussian(), random.gaussian()]
        let p = truth.probabilities(row)
        let u = Double.random(in: 0..<1, using: &random)
        x.append(row)
        y.append(u < p[0] ? 0 : u < p[0] + p[1] ? 1 : 2)
    }
    if let model = OrdinalModel.fit(x, y) {
        // Ошибка оценки порядка 1/√(0,2·3000) ≈ 0,04, допуск это 5 ошибок.
        t.checkClose(model.thresholds[0], -1, tolerance: 0.2, "3000 наблюдений из модели: θ₀")
        t.checkClose(model.thresholds[1], 1, tolerance: 0.2, "θ₁")
        t.checkClose(model.weights[0], -1.5, tolerance: 0.2, "β₁")
        t.checkClose(model.weights[1], -0.8, tolerance: 0.2, "β₂")
    } else {
        t.check(false, "модель на синтетике из самой модели сошлась")
    }

    let separated = OrdinalModel.fit([[-2], [-1.9], [0], [0.1], [2], [2.1]], [0, 0, 1, 1, 2, 2])
    t.check(separated != nil && separated!.weights.allSatisfy(\.isFinite) && separated!.weights[0] > 0,
            "классы разделены полностью: расчёт сошёлся, вес конечен (\(fmt(separated?.weights.first ?? .nan)))")
    t.check(OrdinalModel.fit([[0], [1]], [0, 1]) == nil && OrdinalModel.fit([], []) == nil
                && OrdinalModel.fit([[.nan], [0], [1]], [0, 1, 2]) == nil,
            "нет класса, пустой вход или NaN: nil")

    t.checkClose(ResearchStatistics.spearman([1, 2, 3, 4, 5], [2, 1, 4, 3, 5]) ?? .nan, 0.8, tolerance: 1e-6,
                 "Спирмен: 1 − 6·4/(5·24)")
    t.checkClose(ResearchStatistics.spearman([1, 1, 2], [1, 2, 3]) ?? .nan, 3.0.squareRoot() / 2, tolerance: 1e-6,
                 "Спирмен с повтором: √3/2")
    t.check(ResearchStatistics.spearman([1, 1, 1], [1, 2, 3]) == nil && ResearchStatistics.spearman([], []) == nil
                && ResearchStatistics.spearman([1, 2], [1]) == nil,
            "постоянный ряд, пустой и разная длина: nil")
    let interval = ResearchStatistics.spearmanInterval(rho: 0.5, effectiveCount: 28)
    t.checkClose(interval?.lowerBound ?? .nan, 0.1327, tolerance: 1e-4, "интервал при ρ = 0,5, n* = 28: низ")
    t.checkClose(interval?.upperBound ?? .nan, 0.7465, tolerance: 1e-4, "верх")
    t.check(ResearchStatistics.spearmanInterval(rho: 0.5, effectiveCount: 3) == nil
                && ResearchStatistics.spearmanInterval(rho: 1, effectiveCount: 30) == nil,
            "n* ≤ 3 или |ρ| = 1: интервала нет")
    t.checkClose(ResearchStatistics.effectiveCount(n: 40, r1: 0.5, r2: 0.5), 24, tolerance: 1e-6, "n* при 40, 0,5, 0,5")
    t.checkClose(ResearchStatistics.effectiveCount(n: 40, r1: 0.5, r2: -0.5), 40, tolerance: 1e-6, "n* при 0,5 и −0,5")
    t.checkClose(ResearchStatistics.lagOneAutocorrelation([1, -1, 1, -1]), -0.75, tolerance: 1e-6,
                 "автокорреляция 1, −1, 1, −1")

    let days = [0.0, 1, 2, 3, 4, 5]
    let bump = [1.0, -2, 1, 1, -2, 1]
    let line = days.map { 3 + 2 * $0 }
    let flat = ResearchStatistics.linearResiduals(x: days, y: line) ?? []
    t.check(flat.count == 6 && flat.allSatisfy { abs($0) < 1e-9 }, "остатки точной прямой нулевые")
    let rest = ResearchStatistics.linearResiduals(x: days, y: zip(line, bump).map { $0 + $1 }) ?? []
    t.check(rest.count == 6 && zip(rest, bump).allSatisfy { abs($0 - $1) < 1e-9 },
            "прямая плюс перпендикулярная добавка: остатки равны добавке")
    t.check(ResearchStatistics.linearResiduals(x: [1, 1], y: [1, 2]) == nil, "все x равны: nil")
    t.checkClose(ResearchStatistics.ordinalEffectiveSize([10, 20, 10]), 33.75, tolerance: 0.01, "m для 10/20/10")
    t.checkClose(ResearchStatistics.ordinalEffectiveSize([5, 30, 5]), 22.97, tolerance: 0.01, "m для 5/30/5")
}

// MARK: - Тема 1

private func bySession(_ index: Int, _ row: ReserveRow) -> String { row.sessionID }

private func accuracy(_ folds: [ReserveFold], _ rows: [ReserveRow]) -> Double {
    let correct = folds.reduce(0) { sum, fold in sum + fold.predictions.filter { rows[$0.key].label == $0.value }.count }
    return Double(correct) / Double(rows.count)
}

private func checkReserve(_ t: TestRunner) {
    t.section("Исследование: запас повторений (синтетика)")
    let linked = Synthetic.reserveRows(seed: 1, linked: true)
    if case .computed(let result) = ReserveAnalysis.analyze(linked, permutations: 199, seed: 122) {
        t.info("точность \(fmt(result.accuracy)), базовая \(fmt(result.baseline)), правило \(fmt(result.ruleAccuracy)), "
               + "темп \(fmt(result.tempoOnlyAccuracy ?? .nan)), пульс \(fmt(result.pulseOnlyAccuracy ?? .nan)), p = \(fmt(result.pValue))")
        t.check(result.accuracy - result.baseline >= 0.10, "связь заложена: точность выше базовой хотя бы на 0,10")
        t.check(result.pValue <= 0.05 && result.pValue >= 1.0 / 200, "p ≤ 0,05 и не меньше 1/200: нулём p не бывает")
        t.check(ReserveAnalysis.conclusion(result).hasPrefix("по темпу и пульсу запас угадывается"), "вывод: угадывается")
        t.check(result.folds.count == 12 && Set(result.folds.map(\.heldOut)) == Set(linked.map(\.sessionID)),
                "программа убирает по одной тренировке целиком: 12 шагов")
        var seen: [Int: Int] = [:]
        var honest = true
        for fold in result.folds {
            for row in fold.predictions.keys {
                seen[row, default: 0] += 1
                honest = honest && linked[row].sessionID == fold.heldOut
            }
        }
        t.check(seen.count == linked.count && seen.values.allSatisfy { $0 == 1 } && honest,
                "каждый подход предсказан один раз, моделью без его тренировки")
        checkReserveNumbers(t, linked, result)
    } else {
        t.check(false, "связь заложена: расчёт выполнен")
    }

    var false1 = 0
    for seed in 0..<20 {
        let rows = Synthetic.reserveRows(seed: UInt64(100 + seed), linked: false)
        if let result = ReserveAnalysis.evaluate(rows, permutations: 39, seed: 122), result.pValue <= 0.05 { false1 += 1 }
    }
    // При верном расчёте вероятность пяти и больше 0,26 %.
    t.check(false1 <= 4, "связи нет, 20 наборов: p ≤ 0,05 у \(false1) (не больше 4)")

    // Через evaluate: с одной отметкой на тренировку минимум «две разные отметки» не набирается.
    let same = linked.map { row in
        var copy = row
        copy.label = (Int(row.sessionID.dropFirst()) ?? 0) % 3
        // Признаки выдают отметку дня: точность высокая, и перемешивание по всем тренировкам
        // сразу дало бы малое p.
        copy.features = [Double(copy.label), Double(copy.label) * 10]
        return copy
    }
    t.check(ReserveAnalysis.evaluate(same, permutations: 39, seed: 122)?.pValue == 1,
            "отметка одна на тренировку: перестановка внутри дня ничего не меняет, p = 1")

    var byRow: [Double] = []
    var byDay: [Double] = []
    for seed in 0..<20 {
        let rows = Synthetic.dayLeakRows(seed: UInt64(200 + seed))
        if let folds = ReserveAnalysis.crossValidate(rows, group: { index, _ in String(index) }) {
            byRow.append(accuracy(folds, rows))
        }
        if let folds = ReserveAnalysis.crossValidate(rows, group: bySession) { byDay.append(accuracy(folds, rows)) }
    }
    t.check(byRow.count == 20 && byDay.count == 20 && mean(byRow) - mean(byDay) >= 0.10,
            "утечка дня: деление по подходам \(fmt(mean(byRow))), по тренировкам \(fmt(mean(byDay))), разница не меньше 0,10")

    let spoiled = linked.map { row in
        var copy = row
        if row.sessionID == "t0" { copy.features = row.features.map { $0 * 1000 } }
        return copy
    }
    let clean = ReserveAnalysis.crossValidate(linked, group: bySession)?.first { $0.heldOut == "t0" }
    let dirty = ReserveAnalysis.crossValidate(spoiled, group: bySession)?.first { $0.heldOut == "t0" }
    t.check(clean != nil && clean?.norm == dirty?.norm && clean?.model == dirty?.model,
            "утечка нормы: признаки убранной тренировки ×1000 не меняют ни норму, ни модель её шага")

    func missing(_ rows: [ReserveRow]) -> [Requirement] {
        if case .insufficient(let all) = ReserveAnalysis.analyze(rows, permutations: 19, seed: 122) {
            return all.filter { !$0.met }
        }
        return []
    }
    let seven = missing(Synthetic.reserveRows(seed: 1, linked: true, workouts: 7))
    t.check(seven.contains { $0.name == "тренировок" && $0.have == 7 && $0.need == 8 }, "7 тренировок: есть 7 из 8")
    var zeros = 0
    let four = linked.map { row in
        var copy = row
        if row.label == 0 {
            zeros += 1
            if zeros > 4 { copy.label = 1 }
        }
        return copy
    }
    t.check(missing(four).contains { $0.name == "подходов с отметкой «0»" && $0.have == 4 && $0.need == 5 },
            "4 подхода «0»: есть 4 из 5")
    let uneven = (0..<40).map { i in
        // 5 «0», 5 «3+», 30 «1-2», разложены по 10 тренировкам.
        ReserveRow(sessionID: "s\(i % 10)", exercise: "squat", features: [0, 0], label: i < 5 ? 0 : i < 10 ? 2 : 1)
    }
    let m = missing(uneven)
    t.check(m.count == 1 && m[0].name == "эффективное число наблюдений m" && abs(m[0].have - 22.97) < 0.01 && m[0].need == 30,
            "классы 5/30/5: не хватает только m = \(fmt(m.first?.have ?? .nan)) из 30")
}

/// Итоговые числа отчёта, посчитанные ещё раз прямо из отметок и предсказаний.
private func checkReserveNumbers(_ t: TestRunner, _ rows: [ReserveRow], _ result: ReserveResult) {
    let n = Double(rows.count)
    var table = Array(repeating: [0, 0, 0], count: 3)
    for (i, row) in rows.enumerated() {
        if let predicted = result.predictions[i] { table[row.label][predicted] += 1 }
    }
    let rowSums = table.map { $0.reduce(0, +) }
    t.check(result.confusion == table && table != (0..<3).map { c in table.map { $0[c] } },
            "таблица: строка это отметка, столбец предсказание (таблица несимметрична, перестановка была бы видна)")
    t.check(Set(rowSums).count > 1 && result.baseline == Double(rowSums.max() ?? 0) / n,
            "базовая точность это доля самого частого класса: классы \(rowSums)")
    t.checkClose(result.accuracy, Double((0..<3).reduce(0) { $0 + table[$1][$1] }) / n, tolerance: 1e-12,
                 "точность = диагональ таблицы, делённая на число подходов")
    let error = (0..<3).flatMap { a in (0..<3).map { b in table[a][b] * abs(a - b) } }.reduce(0, +)
    t.checkClose(result.meanClassError, Double(error) / n, tolerance: 1e-12, "средняя ошибка в классах")

    // Первый признак выдаёт отметку, второй чистый шум.
    var random = SeededRandom(seed: 7)
    let oneSided = rows.map { row in
        var copy = row
        copy.features = [Double(row.label), random.gaussian()]
        return copy
    }
    let single = ReserveAnalysis.evaluate(oneSided, permutations: 0, seed: 122)
    let tempoOnly = single?.tempoOnlyAccuracy ?? .nan, pulseOnly = single?.pulseOnlyAccuracy ?? .nan
    t.check(tempoOnly - pulseOnly >= 0.3,
            "отметку выдаёт только темп: «только темп» \(fmt(tempoOnly)), «только пульс» \(fmt(pulseOnly))")

    func conclusion(p: Double, accuracy: Double) -> String {
        var copy = result
        (copy.pValue, copy.accuracy, copy.baseline) = (p, accuracy, 0.5)
        return ReserveAnalysis.conclusion(copy)
    }
    t.check(conclusion(p: 0.01, accuracy: 0.6) == "по темпу и пульсу запас угадывается лучше базового угадывания"
                && conclusion(p: 0.01, accuracy: 0.5) == "признаки связаны с запасом, но пользы для угадывания нет"
                && conclusion(p: 0.05, accuracy: 0.6) == "связь не обнаружена; это не доказывает, что её нет",
            "три вывода: лучше базового, связь без пользы, не обнаружена (p = 0,05 ещё не меньше 0,05)")
}

// MARK: - Тема 2

/// Вывод о связи и интервал по ряду с памятью.
private func checkLinkInterval(_ t: TestRunner) {
    func result(p: Double, _ interval: ClosedRange<Double>?) -> ReadinessLinkResult {
        ReadinessLinkResult(count: 40, rho: 0.3, pValue: p, permutations: 1999, effectiveCount: 20, interval: interval)
    }
    t.check(!result(p: 0.01, -0.05...0.6).isLinked && !result(p: 0.01, nil).isLinked
                && !result(p: 0.05, 0.1...0.6).isLinked && result(p: 0.01, 0.1...0.6).isLinked,
            "«связь есть» только при p < 0,05 и интервале без нуля вместе")

    // Обе величины меняются плавно, с периодом 10 тренировок: соседние дни похожи.
    // При периоде 20 было бы n* < 3, и интервала по правилу нет.
    let workouts = (0..<40).map { i in
        let phase = 2 * Double.pi * Double(i) / 10
        return ReadinessWorkout(sessionIndex: i, day: 2 * i, readiness: sin(phase), result: sin(phase + 1))
    }
    guard case .computed(let smooth) = ReadinessAnalysis.analyze(
        ReadinessTable(workouts: workouts, units: []), permutations: 19, seed: 123) else {
        t.check(false, "ряд с памятью: расчёт выполнен")
        return
    }
    t.check(smooth.effectiveCount < 20 && smooth.interval != nil
                && smooth.interval == ResearchStatistics.spearmanInterval(rho: smooth.rho,
                                                                          effectiveCount: smooth.effectiveCount),
            "ряд с памятью: из 40 тренировок независимых n* = \(fmt(smooth.effectiveCount)), интервал построен по n*")
}

private func link(_ sessions: [ResearchSession], permutations: Int = 199) -> ReadinessLinkResult? {
    if case .computed(let result) = ReadinessAnalysis.analyze(sessions, permutations: permutations, seed: 123) {
        return result
    }
    return nil
}

private func checkReadinessLink(_ t: TestRunner) {
    t.section("Исследование: готовность и результат (синтетика)")
    checkLinkInterval(t)
    t.checkClose(ReadinessAnalysis.quality(weightKg: 100, reps: 8, reserve: .oneOrTwo), 486.753, tolerance: 0.001,
                 "итог подхода 100 кг × 8, «1-2»")

    if let result = link(Synthetic.sessions(seed: 3, options: .init(readinessEffect: 0.03))) {
        t.info("ρ = \(fmt(result.rho)), p = \(fmt(result.pValue)), n* = \(fmt(result.effectiveCount))")
        t.check(result.count == 40 && result.rho >= 0.5, "связь заложена (k = 0,03): ρ не меньше 0,5")
        t.check(result.pValue <= 0.05 && result.pValue >= 1.0 / 200, "p ≤ 0,05 и не меньше 1/200")
        t.check(ReadinessAnalysis.conclusion(result).hasPrefix("связь есть, положительная"), "вывод: связь есть")
    } else {
        t.check(false, "связь заложена: расчёт выполнен")
    }

    var tautology: [Double] = []
    var ours: [Double] = []
    var countsMatch = true
    for seed in 0..<20 {
        let sessions = Synthetic.sessions(seed: UInt64(300 + seed), options: .init(lightDays: true))
        let readiness = sessions.compactMap { $0.readiness?.hrvDeviationSD }
        let weights = sessions.compactMap { $0.sets[0].row.weightKg }
        tautology.append(ResearchStatistics.spearman(readiness, weights) ?? 0)
        ours.append(link(sessions, permutations: 1)?.rho ?? .nan)
        let table = ReadinessAnalysis.table(sessions)
        let lightDays = sessions.filter { ($0.readiness?.multiplier ?? 1) < 1 }.count
        countsMatch = countsMatch && lightDays > 0
            && table.units.filter { $0.exclusion == .lightened }.count == lightDays * 3
    }
    t.check(mean(tautology) >= 0.5, "тавтология есть: готовность с самим весом ρ в среднем \(fmt(mean(tautology)))")
    t.check(abs(mean(ours)) <= 0.15, "наша мера без связи: среднее ρ \(fmt(mean(ours))) по модулю не больше 0,15")
    t.check(countsMatch, "исключено ровно столько упражнений, сколько их в облегчённые дни")

    var raw: [Double] = []
    var detrended: [Double] = []
    for seed in 0..<20 {
        let sessions = Synthetic.sessions(seed: UInt64(400 + seed), options: .init(readinessTrend: true))
        let days = ReadinessAnalysis.table(sessions).included
        raw.append(ResearchStatistics.spearman(days.compactMap(\.readiness), days.compactMap(\.rawResult)) ?? 0)
        detrended.append(link(sessions, permutations: 1)?.rho ?? .nan)
    }
    t.check(mean(raw) >= 0.4, "готовность растёт вместе с силой: без вычитания роста ρ в среднем \(fmt(mean(raw)))")
    t.check(abs(mean(detrended)) <= 0.15, "с вычитанием роста: среднее ρ \(fmt(mean(detrended)))")

    var false2 = 0
    for seed in 0..<20 {
        if let result = link(Synthetic.sessions(seed: UInt64(500 + seed))), result.pValue <= 0.05 { false2 += 1 }
    }
    t.check(false2 <= 4, "связи нет, 20 наборов: p ≤ 0,05 у \(false2) (не больше 4)")

    if case .insufficient(let need) = ReadinessAnalysis.analyze(
        Synthetic.sessions(seed: 1, options: .init(workouts: 19)), permutations: 19, seed: 123) {
        t.check(need.count == 1 && need[0].have == 19 && need[0].need == 20, "19 тренировок: данных мало, есть 19 из 20")
    } else {
        t.check(false, "19 тренировок: данных мало")
    }

    let base = Synthetic.sessions(seed: 1, options: .init(workouts: 8))
    var strong = base
    strong[0].sets[0].row.repsActual = 8
    strong[0].sets[0].row.rir = .threeOrMore
    let strongUnit = ReadinessAnalysis.table(strong).units.first { $0.sessionIndex == 0 && $0.exercise == "squat" }
    t.check(strongUnit?.exclusion == nil && strongUnit?.quality != nil, "8 повторений с «3+» не исключены: потолка нет")

    // Вторая тренировка того же дня, позже первой; у первой упражнения негодные.
    var twice = base
    var second = base[0]
    second.folder = "later"
    second.sessionID = UUID()
    second.start = base[0].start.addingTimeInterval(3_600)
    twice.append(second)
    for i in 0..<3 { twice[0].sets[i].row.rir = nil }
    let table = ReadinessAnalysis.table(twice)
    t.check(table.workouts.first { $0.sessionIndex == 8 }?.exclusion == .secondOfDay
                && table.workouts.first { $0.sessionIndex == 0 }?.exclusion == .noExercises,
            "две тренировки за день: вторая не заменяет первую с негодным результатом")
    // Случайный запуск без подходов в тот же день раньше настоящей тренировки.
    var blank = base
    var launch = base[0]
    launch.folder = "blank"
    launch.sessionID = UUID()
    launch.start = base[0].start.addingTimeInterval(-600)
    launch.sets = []
    blank.append(launch)
    let blankTable = ReadinessAnalysis.table(blank).workouts
    t.check(blankTable.first { $0.sessionIndex == 0 }?.exclusion == nil
                && blankTable.first { $0.sessionIndex == 8 }?.exclusion == .noExercises,
            "запись без подходов день не занимает: настоящая тренировка через 10 минут входит")
    var silent = base
    silent[1].readiness = nil
    silent[2].hasEvents = false
    let reasons = ReadinessAnalysis.table(silent).workouts.map(\.exclusion)
    t.check(reasons[1] == .noReadiness && reasons[2] == .noEvents, "без готовности и без событий тренировка не входит")

    // Облегчённый день: решает isLightDay и вес на штанге.
    func lightUnit(weight: Double) -> ExerciseExclusion? {
        var sessions = base
        let detail = "set=1;kind=work;day=\(planDay);target_reps=5;target_rir=1-2;weight=20;plan_weight=20;light=1"
        sessions[0].sets[0].plan = Recording.SetPlan(detail: detail)
        sessions[0].sets[0].row.weightKg = weight
        return ReadinessAnalysis.table(sessions).units.first { $0.sessionIndex == 0 && $0.exercise == "squat" }?.exclusion
    }
    t.check(lightUnit(weight: 20) == nil, "облегчённый день, поставлен плановый вес: подход входит")
    t.check(lightUnit(weight: 17.5) == .lightened, "облегчённый день, план снизить было некуда, вес ниже: не входит")
    var later = base
    later[0].sets[0].plan = nil
    var spare = later[0].sets[0]
    spare.row.setNumber = 4
    spare.plan = base[0].sets[0].plan
    spare.plan?.kind = .warmup
    later[0].sets.append(spare)
    t.check(ReadinessAnalysis.table(later).units.first { $0.sessionIndex == 0 && $0.exercise == "squat" }?.exclusion
                == .noWorkSet, "только разминка и подход без плана: рабочего подхода нет")
    let few = ReadinessAnalysis.table(Synthetic.sessions(seed: 1, options: .init(workouts: 5))).units
    t.check(few.count == 15 && few.allSatisfy { $0.exclusion == .rare }, "упражнение в 5 тренировках: не входит")
}

// MARK: - Отбор подходов темы 1

private func goodSet(_ number: Int, _ exercise: String = "squat") -> ResearchSet {
    ResearchSet(row: Recording.SetRow(setNumber: number, exercise: exercise, weightKg: 60, tStart: 0, tEnd: 20,
                                      repsCounted: 5, repsActual: 5, rir: .oneOrTwo),
                plan: nil, motion: .tempo(Synthetic.tempo(slowdown: 0.15), regularMarks: true), pulseRise: 20)
}

private func checkSelection(_ t: TestRunner) {
    t.section("Исследование: отбор подходов")
    var sessions = Synthetic.sessions(seed: 1, options: .init(workouts: 4))
    for i in 0..<3 { sessions[i].sets = [goodSet(1)] }

    var bad: [(ReserveExclusion, ResearchSet)] = []
    func add(_ reason: ReserveExclusion, _ change: (inout ResearchSet) -> Void) {
        var set = goodSet(bad.count + 2)
        change(&set)
        bad.append((reason, set))
    }
    let tempo = Synthetic.tempo(slowdown: 0.15)
    add(.custom) { $0.row.exercise = "my" }
    add(.warmup) { $0.plan = Recording.SetPlan(detail: "set=3;kind=warmup;day=\(planDay)") }
    add(.noMark) { $0.row.rir = nil }
    add(.motionRemoved) { $0.motion = .removed }
    add(.noMotion) { $0.motion = .unavailable }
    add(.disagrees) { $0.row.repsActual = 6 }
    add(.irregularMarks) { $0.motion = .tempo(tempo, regularMarks: false) }
    add(.fewIntervals) { $0.motion = .tempo(Synthetic.tempo(slowdown: 0.15, reps: 4), regularMarks: true)
        $0.row.repsActual = 4 }
    add(.noPulse) { $0.pulseRise = nil }
    add(.badFeature) { $0.pulseRise = .nan }
    add(.rareExercise) { $0.row.exercise = "deadlift" }
    sessions[0].sets += bad.map(\.1)
    sessions[3].sets = [goodSet(1)]
    sessions[3].hasEvents = false

    let (rows, verdicts) = ReserveAnalysis.select(sessions)
    let found = verdicts.filter { $0.sessionIndex == 0 && $0.setIndex > 0 }.map(\.exclusion)
    for (i, item) in bad.enumerated() {
        t.check(i < found.count && found[i] == item.0, "причина: \(item.0.rawValue)")
    }
    t.check(verdicts.last?.exclusion == .noEvents, "причина: \(ReserveExclusion.noEvents.rawValue)")
    t.check(rows.count == 3 && verdicts.count == 15 && verdicts.filter { $0.exclusion != nil }.count == 12,
            "сумма сходится: 3 вошли, 12 исключены, всего 15")

    t.check(ResearchData.pulseRise([.init(t: -20, bpm: 100), .init(t: 3, bpm: 110), .init(t: 8, bpm: 120),
                                    .init(t: 13, bpm: 130)], tStart: 0, tEnd: 20) == nil,
            "пульс: замера за 15 с до подхода нет")
    let three = [Recording.HeartRateRow(t: -1, bpm: 100), .init(t: 3, bpm: 110), .init(t: 8, bpm: 120)]
    t.check(ResearchData.pulseRise(three, tStart: 0, tEnd: 20) == nil, "пульс: меньше 3 замеров в подходе")
    t.check(ResearchData.pulseRise(three + [.init(t: 12, bpm: 125)], tStart: 0, tEnd: 30) == nil,
            "пульс: перед концом подхода 18 с без замера")
    t.check(ResearchData.pulseRise(three + [.init(t: 12, bpm: 125)], tStart: 0, tEnd: 20) == 25, "пульс: подъём 25")
}

// MARK: - Событие готовности

private func checkReadinessStamp(_ t: TestRunner) {
    t.section("Событие readiness")
    typealias Stamp = Recording.ReadinessStamp
    let full = Stamp(zone: .yellow, multiplier: 0.75, hrvDeviationSD: -0.62, restingHeartRateDeviationSD: 0.4,
                     sleepHours: 6.5)
    t.check(full.detail == "zone=yellow;multiplier=0.75;hrv_sd=-0.62;rhr_sd=0.40;sleep_h=6.50", "строка: \(full.detail)")
    t.check(Stamp(detail: full.detail) == full, "туда и обратно")
    let none = Stamp(zone: nil, multiplier: 1)
    t.check(none.detail == "zone=none;multiplier=1.00" && Stamp(detail: none.detail) == none, "zone=none, значений нет")
    t.check(Stamp(detail: full.detail + ";mood=good") == full, "незнакомый ключ пропущен")
    for (detail, name) in [("zone=green;multiplier=0", "множитель 0"), ("zone=green;multiplier=1.2", "множитель 1,2"),
                           ("zone=green;multiplier=1;hrv_sd=nan", "hrv_sd не число"),
                           ("zone=green;multiplier=1;sleep_h=abc", "sleep_h не число"),
                           ("zone=blue;multiplier=1", "незнакомая зона"), ("multiplier=1", "нет зоны"),
                           ("zone=green", "нет множителя")] {
        t.check(Stamp(detail: detail) == nil, "не разбирается: \(name)")
    }
    let plan = "set=1;kind=warmup;day=\(planDay)"
    var events = [Recording.EventRow(t: 0, event: "session_start"), .init(t: 5, event: "set_plan", detail: plan)]
    let plans = Recording.setPlans(in: events)
    t.check(Recording.readinessStamp(in: events) == nil && plans.count == 1, "запись без события читается")
    events.insert(.init(t: 0, kind: .readiness, detail: "сломано"), at: 1)
    events.insert(.init(t: 0, kind: .readiness, detail: full.detail), at: 2)
    t.check(Recording.readinessStamp(in: events) == full && Recording.setPlans(in: events) == plans,
            "берётся первая разобранная строка, планы подходов не меняются")
}

// MARK: - Таблица счёта и отчёт

private func checkCountingAndReport(_ t: TestRunner) {
    t.section("Исследование: таблица счёта и отчёт")
    var sessions = Synthetic.sessions(seed: 1, options: .init(workouts: 1))
    var sets = [goodSet(1), goodSet(2), goodSet(3), goodSet(4, "my"), goodSet(5)]
    sets[0].row.repsCounted = 6
    sets[2].row.repsCounted = 4
    sets[4].row.repsCounted = nil
    sessions[0].sets = sets
    let table = CountingTable(sessions)
    let line = table.lines.first
    t.check(table.lines.count == 1 && line?.sets == 3 && line?.counted == 15 && line?.confirmed == 15 && line?.exact == 1,
            "ошибки +1, 0, −1: подходов 3, точно 1")
    t.check(line?.meanError == 0 && abs((line?.meanAbsoluteError ?? 0) - 2.0 / 3) < 1e-9, "средняя 0, без знака 2/3")
    t.check(table.total == 5 && table.excluded[.custom] == 1 && table.excluded[.noCounter] == 1,
            "своё упражнение и пустой счёт не входят")

    let short = ResearchResults(ResearchDataset(sessions: Array(Synthetic.demoDataset().sessions.prefix(7))),
                                permutations: 19)
    let report = ResearchReport.markdown(short, version: "x", synthetic: false)
    t.check(report.contains("тренировок: есть 7 из 8") && report.contains("тренировок: есть 7 из 20"),
            "мало данных: названо, чего и сколько не хватает")
    t.check(!report.contains("Доля угаданных подходов:") && !report.contains("p = ") && !report.contains("ρ = "),
            "без минимума в отчёте нет ни точности, ни p, ни ρ")
    t.check(report.contains(CountingTable.warning) && report.contains("Один участник")
                && report.contains("## Исключённые по причинам"), "оговорки и счёт исключённых в отчёте есть")
    t.check(!report.contains(ResearchReport.syntheticMark)
                && ResearchReport.markdown(short, version: "x", synthetic: true).hasPrefix(ResearchReport.syntheticMark),
            "пометка о синтетике первой строкой только у --demo")
    let empty = ResearchResults(ResearchDataset(), permutations: 19)
    t.check(ResearchReport.markdown(empty, version: "x", synthetic: false).contains("Данных мало"),
            "пустые данные: отчёт «данных мало»")
}

// MARK: - Чтение с диска

private func checkFiles(_ t: TestRunner) {
    t.section("Исследование: чтение записей и отбор")
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("research test \(UUID().uuidString)")
    defer { try? manager.removeItem(at: root) }

    var config = SyntheticSetConfig(exercise: .squat, eccentric: Array(repeating: 1, count: 6),
                                    concentric: [1, 1, 1, 1.2, 1.4, 1.4], pauseAtFar: Array(repeating: 0, count: 6),
                                    pauseAtStart: Array(repeating: 0.5, count: 6))
    config.seed = 1
    let squat = SyntheticSet(config)
    let motion = squat.samples.map { s in
        Recording.MotionRow(t: s.time, uaX: s.userAcceleration.x, uaY: s.userAcceleration.y, uaZ: s.userAcceleration.z,
                            gX: s.gravity.x, gY: s.gravity.y, gZ: s.gravity.z)
    }
    let end = squat.duration
    let rates = [Recording.HeartRateRow(t: -3, bpm: 100), .init(t: 3, bpm: 110), .init(t: 8, bpm: 120),
                 .init(t: 13, bpm: 130), .init(t: 18, bpm: 128), .init(t: end + 4, bpm: 150)]
    let setRows = [Recording.SetRow(setNumber: 1, exercise: "squat", weightKg: 60, tStart: 0, tEnd: end,
                                    repsCounted: 6, repsActual: 6, rir: .oneOrTwo)]
    let stamp = Recording.ReadinessStamp(zone: .green, multiplier: 1, hrvDeviationSD: 0.5)
    let events = [Recording.EventRow(t: 0, event: "session_start"), .init(t: 0, kind: .readiness, detail: stamp.detail)]
    let files: [String: Data] = [
        "motion.csv": Recording.csvData(motion), "heart_rate.csv": Recording.csvData(rates),
        "sets.csv": Recording.csvData(setRows), "events.csv": Recording.csvData(events),
    ]

    func write(_ path: String, id: UUID, change: (inout [String: Data]) -> Void = { _ in }) {
        let folder = root.appendingPathComponent(path)
        let anchor = Recording.ClockAnchor(unixTimeS: 1_800_000_000, systemUptimeS: 100)
        let meta = Recording.Meta(
            formatVersion: Recording.formatVersion, sessionID: id, folderName: folder.lastPathComponent,
            timeZoneIdentifier: "Europe/Moscow", startAnchor: anchor, appVersion: "1.0", requestedMotionHz: 100,
            files: files.keys.sorted().map { .init(name: $0, bytes: files[$0]!.count, rows: 0, skippedRows: 0) })
        var content = files
        content["meta.json"] = try? Recording.encodeMeta(meta)
        change(&content)
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in content { try? data.write(to: folder.appendingPathComponent(name)) }
    }

    let id = UUID()
    write("Sessions/b-full", id: id)
    write("Sessions/a-copy", id: id) { $0["heart_rate.csv"] = nil }
    write("Sessions/c-badsets", id: UUID()) { $0["sets.csv"] = Data("мусор\n".utf8) }
    write("Sessions/d-cutmotion", id: UUID()) { $0["motion.csv"] = $0["motion.csv"]!.prefix(1000) }
    write("Sessions/e-nometa", id: UUID()) { $0["meta.json"] = nil }
    write("Sessions/f-trial", id: UUID())
    write("Sessions/g-removed", id: UUID()) {
        $0["motion.csv"] = nil
        $0[Recording.removedMotionFileName] = Data("{}".utf8)
    }
    try? manager.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
    try? Data("# пробные\nf-trial # проверка ремешка\nf-trail\n".utf8).write(to: root.appendingPathComponent("exclude.txt"))
    try? Data().write(to: root.appendingPathComponent("Sessions/old.zip"))

    let data = ResearchData.load(root: root)
    let reasons = Dictionary(uniqueKeysWithValues: data.excluded.map { ($0.folder, $0.reason) })
    t.check(data.sessions.map(\.folder) == ["Sessions/b-full", "Sessions/d-cutmotion", "Sessions/g-removed"],
            "вошли: \(data.sessions.map(\.folder).joined(separator: ", "))")
    t.check(reasons.count == 4 && reasons["Sessions/a-copy"] == "вторая копия того же сеанса"
                && reasons["Sessions/c-badsets"]?.hasPrefix("sets.csv") == true
                && reasons["Sessions/e-nometa"]?.hasPrefix("meta.json") == true
                && reasons["Sessions/f-trial"] == "названа в exclude.txt",
            "исключены: копия с меньшим числом файлов, битый sets.csv, без meta.json, из exclude.txt")
    t.check(data.archives == ["Sessions/old.zip"], "архив перечислен")
    t.check(data.excludeProblems == ["нет записи с именем «f-trail»"]
                && ResearchReport.markdown(ResearchResults(data, permutations: 1), version: "x", synthetic: false)
                    .contains("- exclude.txt: нет записи с именем «f-trail»"),
            "опечатка в exclude.txt названа в отчёте")
    guard data.sessions.count == 3, let set = data.sessions[0].sets.first,
          case .tempo(let tempo, let regular) = set.motion else {
        t.check(false, "темп из записи посчитан")
        return
    }
    let direct = TempoTracker.analyze(squat.samples, exercise: .squat).tempo
    t.check(tempo.repCount == 6 && regular, "6 повторений, отметки обычные")
    // Интервалы 2,5; 2,5; 2,5; 2,7; 2,9 с. Допуск: две отметки с ошибкой по 0,06 с.
    t.checkClose(tempo.lastTwoMeanSlowdown ?? .nan, 0.12, tolerance: 0.05, "замедление (0,08 + 0,16)/2")
    t.checkClose(tempo.lastTwoMeanSlowdown ?? .nan, direct.lastTwoMeanSlowdown ?? .nan, tolerance: 0.001,
                 "то же, что на исходных замерах (округление в файле)")
    t.check(set.pulseRise == 30, "подъём пульса 30, а не 50: замер после конца подхода не берётся")
    t.check(data.sessions[0].readiness == stamp && data.sessions[0].hasEvents, "готовность прочитана")
    t.check(data.sessions[1].hasMotion == false && data.sessions[1].sets[0].motion == .unavailable,
            "обрезанный motion.csv: движения нет, подход остаётся")
    t.check(data.sessions[2].sets[0].motion == .removed, "движение удалено ради места")

    let first = ResearchResults(data, permutations: 19)
    let again = ResearchResults(ResearchData.load(root: root), permutations: 19)
    t.check(ResearchReport.markdown(first, version: "x", synthetic: false)
                == ResearchReport.markdown(again, version: "x", synthetic: false)
                && ResearchReport.setsCSV(first) == ResearchReport.setsCSV(again)
                && ResearchReport.workoutsCSV(first) == ResearchReport.workoutsCSV(again),
            "те же данные второй раз: отчёт и оба CSV совпали побайтно")
    let demo = { ResearchResults(Synthetic.demoDataset(), permutations: 19) }
    let one = demo(), two = demo()
    t.check(ResearchReport.markdown(one, version: "x", synthetic: true)
                == ResearchReport.markdown(two, version: "x", synthetic: true)
                && ResearchReport.setsCSV(one) == ResearchReport.setsCSV(two),
            "с посчитанными темами (--demo) тоже совпали")

    // Предсказание в sets.csv стоит у своего подхода. Столбцы: 7 отметка, 11 предсказание.
    if case .computed(let result) = one.reserve {
        let codes = Recording.RepsInReserve.allCases.map(\.rawValue)
        let lines = ResearchReport.setsCSV(one).split(whereSeparator: \.isNewline).dropFirst()
            .map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        let right = lines.count == one.reserveVerdicts.count
            && zip(lines, one.reserveVerdicts).allSatisfy { line, verdict in
                guard let row = verdict.rowIndex else { return line[11].isEmpty }
                return line[7] == codes[one.reserveRows[row].label] && line[11] == result.predictions[row].map { codes[$0] }
            }
        t.check(right, "sets.csv: у каждого подхода своя отметка и своё предсказание")
    } else {
        t.check(false, "--demo: тема 1 посчитана")
    }

    let none = ResearchData.load(root: root.appendingPathComponent("empty"))
    try? Data([0xFF, 0xFE, 0xC3]).write(to: root.appendingPathComponent("empty/exclude.txt"))
    t.check(none.excludeProblems.isEmpty
                && ResearchData.load(root: root.appendingPathComponent("empty")).excludeProblems.count == 1,
            "exclude.txt не в UTF-8: об этом сказано, а не молча пропущено")
    t.check(none.sessions.isEmpty && none.excluded.isEmpty, "пустая папка: ничего, без ошибки")
}
