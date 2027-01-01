import Foundation

// Тема 1: можно ли по замедлению темпа и подъёму пульса угадать отметку запаса (п. 3.2).

/// Один подход, годный для модели.
struct ReserveRow: Sendable {
    var sessionID: String
    var exercise: String
    /// Замедление (доля) и подъём пульса (уд/мин).
    var features: [Double]
    /// 0 = «0», 1 = «1-2», 2 = «3+».
    var label: Int
    /// Что сказало бы правило приложения без обучения; только для сравнения.
    var ruleLabel: Int?
}

/// Норма признаков: средние по упражнениям и общее отклонение от них. Считается только
/// по переданным строкам, иначе проверяемая тренировка подсмотрела бы сама себя.
struct FeatureNorm: Equatable, Sendable {
    let means: [String: [Double]]
    let deviations: [Double]

    init(_ rows: [ReserveRow]) {
        let width = rows.first?.features.count ?? 0
        var sums: [String: [Double]] = [:]
        var counts: [String: Int] = [:]
        for row in rows {
            var sum = sums[row.exercise] ?? Array(repeating: 0, count: width)
            for j in 0..<width { sum[j] += row.features[j] }
            sums[row.exercise] = sum
            counts[row.exercise, default: 0] += 1
        }
        var means: [String: [Double]] = [:]
        for (exercise, sum) in sums { means[exercise] = sum.map { $0 / Double(counts[exercise] ?? 1) } }
        var squares = [Double](repeating: 0, count: width)
        for row in rows {
            for j in 0..<width {
                let rest = row.features[j] - (means[row.exercise]?[j] ?? 0)
                squares[j] += rest * rest
            }
        }
        self.means = means
        deviations = squares.map { ($0 / Double(max(rows.count - 1, 1))).squareRoot() }
    }

    /// nil: упражнения нет в норме.
    func normalized(_ row: ReserveRow) -> [Double]? {
        guard let mean = means[row.exercise] else { return nil }
        return mean.indices.map { deviations[$0] < 1e-12 ? 0 : (row.features[$0] - mean[$0]) / deviations[$0] }
    }
}

/// Один шаг проверки: что убрали, на чём учились и что предсказали.
struct ReserveFold: Sendable {
    let heldOut: String
    let norm: FeatureNorm
    let model: OrdinalModel
    /// Номер строки и предсказанный класс.
    let predictions: [Int: Int]
}

struct ReserveResult: Sendable {
    var count: Int
    var accuracy: Double
    /// Доля самого частого класса среди всех проверяемых подходов.
    var baseline: Double
    var ruleAccuracy: Double
    var tempoOnlyAccuracy: Double?
    var pulseOnlyAccuracy: Double?
    /// [отмечено][предсказано].
    var confusion: [[Int]]
    /// Средняя ошибка в классах.
    var meanClassError: Double
    var pValue: Double
    var permutations: Int
    var folds: [ReserveFold]
    var predictions: [Int: Int]
}

enum ReserveOutcome: Sendable {
    case insufficient([Requirement])
    case notConverged
    case computed(ReserveResult)
}

/// Причины, по которым подход не входит, в порядке проверки.
enum ReserveExclusion: String, CaseIterable, Sendable {
    case noEvents = "нет целых событий"
    case custom = "своё упражнение"
    case warmup = "разминка"
    case noMark = "нет отметки запаса или числа повторений"
    case motionRemoved = "движение удалено ради места"
    case noMotion = "движения нет или оно битое"
    case disagrees = "пересчёт не равен подтверждённому числу"
    case irregularMarks = "есть запасные или поздние отметки"
    case fewIntervals = "меньше 4 интервалов без разрыва"
    case noPulse = "пульса нет"
    case badFeature = "нечисловой признак"
    case rareExercise = "упражнение меньше чем в 3 тренировках"
}

/// Что решено про каждый подход: вошёл (row) или причина.
struct ReserveVerdict: Sendable {
    var sessionIndex: Int
    var setIndex: Int
    var exclusion: ReserveExclusion?
    /// Номер строки модели, если подход вошёл.
    var rowIndex: Int?
}

enum ReserveAnalysis {
    static func select(_ sessions: [ResearchSession]) -> (rows: [ReserveRow], verdicts: [ReserveVerdict]) {
        var verdicts: [ReserveVerdict] = []
        var candidates: [(verdict: Int, row: ReserveRow)] = []
        for (sessionIndex, session) in sessions.enumerated() {
            for (setIndex, set) in session.sets.enumerated() {
                var verdict = ReserveVerdict(sessionIndex: sessionIndex, setIndex: setIndex)
                switch judge(set, session) {
                case .success(let row): candidates.append((verdicts.count, row))
                case .failure(let reason): verdict.exclusion = reason.value
                }
                verdicts.append(verdict)
            }
        }
        // Редкое упражнение считается последним, по уже отобранным подходам.
        var places: [String: Set<String>] = [:]
        for candidate in candidates { places[candidate.row.exercise, default: []].insert(candidate.row.sessionID) }
        var rows: [ReserveRow] = []
        for candidate in candidates {
            if places[candidate.row.exercise, default: []].count < 3 {
                verdicts[candidate.verdict].exclusion = .rareExercise
            } else {
                verdicts[candidate.verdict].rowIndex = rows.count
                rows.append(candidate.row)
            }
        }
        return (rows, verdicts)
    }

    private struct Reason: Error { let value: ReserveExclusion }

    private static func judge(_ set: ResearchSet, _ session: ResearchSession) -> Result<ReserveRow, Reason> {
        func no(_ reason: ReserveExclusion) -> Result<ReserveRow, Reason> { .failure(Reason(value: reason)) }
        guard session.hasEvents else { return no(.noEvents) }
        guard Recording.isKnownExercise(set.row.exercise) else { return no(.custom) }
        guard set.plan?.kind != .warmup else { return no(.warmup) }
        guard let mark = set.row.rir, let actual = set.row.repsActual else { return no(.noMark) }
        let tempo: TempoAnalysis
        let regular: Bool
        switch set.motion {
        case .removed: return no(.motionRemoved)
        case .unavailable: return no(.noMotion)
        case .tempo(let analysis, let regularMarks): (tempo, regular) = (analysis, regularMarks)
        }
        guard tempo.agrees(withActualReps: actual) else { return no(.disagrees) }
        guard regular else { return no(.irregularMarks) }
        // Опора темпа это первые два интервала, итог это последние два: при меньшем числе они пересекаются.
        guard tempo.intervals.filter({ !$0.isGap }).count >= 4 else { return no(.fewIntervals) }
        guard let pulse = set.pulseRise else { return no(.noPulse) }
        guard let slowdown = tempo.lastTwoMeanSlowdown, slowdown.isFinite, pulse.isFinite else {
            return no(.badFeature)
        }
        let rule = tempo.confirmedLevel.map { level in
            switch level {
            case .strongSlowing: 0
            case .slowing: 1
            case .steady: 2
            }
        }
        return .success(ReserveRow(sessionID: session.sessionID.uuidString, exercise: set.row.exercise,
                                   features: [slowdown, pulse], label: label(mark), ruleLabel: rule))
    }

    static func label(_ mark: Recording.RepsInReserve) -> Int {
        switch mark {
        case .zero: 0
        case .oneOrTwo: 1
        case .threeOrMore: 2
        }
    }

    // MARK: - Проверка по тренировкам

    /// Подготовленный шаг: норма и нормированные признаки от отметок не зависят, поэтому
    /// при перестановках считаются один раз.
    private struct Prepared {
        var heldOut: String
        var norm: FeatureNorm
        var train: [Int]
        var trainFeatures: [[Double]]
        var test: [Int]
        var testFeatures: [[Double]]
    }

    private static func prepare(_ rows: [ReserveRow], group: (Int, ReserveRow) -> String) -> [Prepared] {
        let keys = rows.indices.map { group($0, rows[$0]) }
        var order: [String] = []
        var seen: Set<String> = []
        for key in keys where seen.insert(key).inserted { order.append(key) }
        return order.map { held in
            let train = rows.indices.filter { keys[$0] != held }
            let test = rows.indices.filter { keys[$0] == held }
            let norm = FeatureNorm(train.map { rows[$0] })
            let zero = Array(repeating: 0.0, count: rows.first?.features.count ?? 0)
            // Упражнения нет в обучении: признаки считаем средними. После отбора так не бывает.
            return Prepared(heldOut: held, norm: norm,
                            train: train, trainFeatures: train.map { norm.normalized(rows[$0]) ?? zero },
                            test: test, testFeatures: test.map { norm.normalized(rows[$0]) ?? zero })
        }
    }

    private static func run(_ prepared: [Prepared], labels: [Int]) -> [ReserveFold]? {
        var folds: [ReserveFold] = []
        folds.reserveCapacity(prepared.count)
        for step in prepared {
            guard let model = OrdinalModel.fit(step.trainFeatures, step.train.map { labels[$0] }) else { return nil }
            var predictions: [Int: Int] = [:]
            for (i, row) in step.test.enumerated() { predictions[row] = model.predict(step.testFeatures[i]) }
            folds.append(ReserveFold(heldOut: step.heldOut, norm: step.norm, model: model, predictions: predictions))
        }
        return folds
    }

    /// Группа задаётся снаружи только ради самотеста утечки; программа всегда передаёт тренировку.
    static func crossValidate(_ rows: [ReserveRow], group: (Int, ReserveRow) -> String) -> [ReserveFold]? {
        run(prepare(rows, group: group), labels: rows.map(\.label))
    }

    private static func correct(_ folds: [ReserveFold], labels: [Int]) -> Int {
        folds.reduce(0) { sum, fold in sum + fold.predictions.filter { labels[$0.key] == $0.value }.count }
    }

    // MARK: - Итог

    /// Минимум данных (п. 3.2): пока он не набран, ни точности, ни p нет.
    static func requirements(_ rows: [ReserveRow]) -> [Requirement] {
        let sessions = Dictionary(grouping: rows, by: \.sessionID)
        var result = [Requirement(name: "тренировок", have: Double(sessions.count), need: 8)]
        var counts = [0, 0, 0]
        for (label, name) in ["0", "1-2", "3+"].enumerated() {
            let own = rows.filter { $0.label == label }
            counts[label] = own.count
            result.append(Requirement(name: "подходов с отметкой «\(name)»", have: Double(own.count), need: 5))
            result.append(Requirement(name: "тренировок с отметкой «\(name)»",
                                      have: Double(Set(own.map(\.sessionID)).count), need: 3))
        }
        let mixed = sessions.values.filter { Set($0.map(\.label)).count >= 2 }.count
        result.append(Requirement(name: "тренировок с двумя разными отметками", have: Double(mixed), need: 5))
        result.append(Requirement(name: "эффективное число наблюдений m",
                                  have: ResearchStatistics.ordinalEffectiveSize(counts), need: 30))
        return result
    }

    static func analyze(_ rows: [ReserveRow], permutations: Int, seed: UInt64) -> ReserveOutcome {
        let needed = requirements(rows)
        guard needed.allSatisfy(\.met) else { return .insufficient(needed) }
        guard let result = evaluate(rows, permutations: permutations, seed: seed) else { return .notConverged }
        return .computed(result)
    }

    /// Расчёт без проверки минимума. Отдельно от `analyze` только ради самотеста.
    static func evaluate(_ rows: [ReserveRow], permutations: Int, seed: UInt64) -> ReserveResult? {
        guard !rows.isEmpty else { return nil }
        let prepared = prepare(rows) { _, row in row.sessionID }
        let labels = rows.map(\.label)
        guard let folds = run(prepared, labels: labels) else { return nil }
        var predictions: [Int: Int] = [:]
        for fold in folds { predictions.merge(fold.predictions) { first, _ in first } }
        let n = Double(rows.count)
        let observed = correct(folds, labels: labels)
        var confusion = Array(repeating: [0, 0, 0], count: 3)
        var error = 0
        for (row, predicted) in predictions {
            confusion[labels[row]][predicted] += 1
            error += abs(labels[row] - predicted)
        }

        func single(_ feature: Int) -> Double? {
            let reduced = rows.map { row in
                var copy = row
                copy.features = [row.features[feature]]
                return copy
            }
            return crossValidate(reduced) { _, row in row.sessionID }
                .map { Double(correct($0, labels: labels)) / n }
        }

        // Отметки перемешиваются внутри тренировки: состав дня не меняется, рвётся только
        // связь отметки с признаками своего подхода.
        var members: [String: [Int]] = [:]
        var order: [String] = []
        for (i, row) in rows.enumerated() {
            if members[row.sessionID] == nil { order.append(row.sessionID) }
            members[row.sessionID, default: []].append(i)
        }
        var random = SeededRandom(seed: seed)
        var atLeast = 0
        for _ in 0..<permutations {
            var shuffled = labels
            for session in order {
                let indices = members[session] ?? []
                var values = indices.map { labels[$0] }
                ResearchStatistics.shuffle(&values, using: &random)
                for (index, value) in zip(indices, values) { shuffled[index] = value }
            }
            // Несошедшийся расчёт считаем в пользу случайности: так p не занижается.
            guard let other = run(prepared, labels: shuffled) else {
                atLeast += 1
                continue
            }
            if correct(other, labels: shuffled) >= observed { atLeast += 1 }
        }

        return ReserveResult(
            count: rows.count, accuracy: Double(observed) / n,
            baseline: Double((0..<3).map { label in labels.filter { $0 == label }.count }.max() ?? 0) / n,
            ruleAccuracy: Double(rows.filter { $0.ruleLabel == $0.label }.count) / n,
            tempoOnlyAccuracy: single(0), pulseOnlyAccuracy: single(1),
            confusion: confusion, meanClassError: Double(error) / n,
            // +1 в числителе и знаменателе (Phipson и Smyth): настоящий порядок это тоже перестановка.
            pValue: Double(atLeast + 1) / Double(permutations + 1), permutations: permutations,
            folds: folds, predictions: predictions)
    }

    /// Вывод словами выбирает код, а не человек, глядя на числа.
    static func conclusion(_ result: ReserveResult) -> String {
        if result.pValue < 0.05 {
            return result.accuracy > result.baseline
                ? "по темпу и пульсу запас угадывается лучше базового угадывания"
                : "признаки связаны с запасом, но пользы для угадывания нет"
        }
        return "связь не обнаружена; это не доказывает, что её нет"
    }
}
