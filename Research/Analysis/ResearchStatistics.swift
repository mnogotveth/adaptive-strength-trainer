import Foundation

// Статистика исследовательской части. Источники формул: docs/research/analysis-methods.md.

/// Порядковая логистическая регрессия (пропорциональные шансы) на три класса: 0, 1, 2.
///
/// P(y ≤ k) = σ(θ_k − η), η = Σ β_j x_j, θ_0 < θ_1. Веса общие для обеих границ: на десятках
/// подходов отдельные веса для каждой границы оценить не на чем.
struct OrdinalModel: Equatable, Sendable {
    /// Две границы θ_0 < θ_1.
    let thresholds: [Double]
    let weights: [Double]

    /// Минимум −Σ ln P(y_i) + (ridge/2)·Σβ² методом Ньютона. Штраф держит веса конечными,
    /// когда классы разделились полностью. Логарифм правдоподобия вогнут (Pratt 1981), поэтому
    /// минимум один. nil: расчёт не сошёлся, в обучении нет какого-то класса или вход испорчен.
    static func fit(_ x: [[Double]], _ y: [Int], ridge: Double = 1) -> OrdinalModel? {
        guard let width = x.first?.count, x.count == y.count, ridge >= 0,
              x.allSatisfy({ $0.count == width && $0.allSatisfy(\.isFinite) }),
              y.allSatisfy({ (0...2).contains($0) }) else { return nil }
        var counts = [0, 0, 0]
        for label in y { counts[label] += 1 }
        guard counts.allSatisfy({ $0 > 0 }) else { return nil }

        // Признаки одним массивом: расчёт повторяется тысячи раз при перестановках.
        let flat = x.flatMap { $0 }
        let size = 2 + width
        // Начало: границы из долей классов, веса нулевые.
        let low = Double(counts[0]) / Double(y.count)
        let high = Double(counts[0] + counts[1]) / Double(y.count)
        var point = [Double](repeating: 0, count: size)
        point[0] = log(low / (1 - low))
        point[1] = log(high / (1 - high))

        var gradient = [Double](repeating: 0, count: size)
        var hessian = [Double](repeating: 0, count: size * size)
        var value = objective(point, flat, y, width, ridge)
        for _ in 0...50 {
            derivatives(point, flat, y, width, ridge, &gradient, &hessian)
            if gradient.allSatisfy({ abs($0) < 1e-8 }) {
                return OrdinalModel(thresholds: [point[0], point[1]], weights: Array(point[2...]))
            }
            guard let step = solve(hessian, gradient) else { return nil }
            var scale = 1.0
            var accepted = false
            for _ in 0..<50 {
                var candidate = point
                for i in 0..<size { candidate[i] -= scale * step[i] }
                if candidate[0] < candidate[1] {
                    let next = objective(candidate, flat, y, width, ridge)
                    // Запас на ошибку округления: у самого минимума функция не меняется в последних знаках.
                    if next <= value + 1e-12 * (1 + abs(value)) {
                        point = candidate
                        value = next
                        accepted = true
                        break
                    }
                }
                scale /= 2
            }
            if !accepted { return nil }
        }
        return nil
    }

    /// Вероятности трёх классов.
    func probabilities(_ x: [Double]) -> [Double] {
        var eta = 0.0
        for (weight, value) in zip(weights, x) { eta += weight * value }
        let first = Self.logistic(thresholds[0] - eta)
        let second = Self.logistic(thresholds[1] - eta)
        return [first, second - first, Self.logistic(eta - thresholds[1])]
    }

    /// Самый вероятный класс; при равенстве меньший запас (осторожнее).
    func predict(_ x: [Double]) -> Int {
        let p = probabilities(x)
        var best = 0
        for k in 1..<3 where p[k] > p[best] { best = k }
        return best
    }

    private static func logistic(_ z: Double) -> Double {
        z >= 0 ? 1 / (1 + exp(-z)) : exp(z) / (1 + exp(z))
    }

    /// Границы отрезка (b, a) для наблюдения: P = σ(a) − σ(b).
    private static func bounds(_ point: [Double], _ x: [Double], _ row: Int, _ label: Int,
                               _ width: Int) -> (upper: Double, lower: Double) {
        var eta = 0.0
        for j in 0..<width { eta += point[2 + j] * x[row * width + j] }
        return (label == 2 ? .infinity : point[label] - eta,
                label == 0 ? -.infinity : point[label - 1] - eta)
    }

    private static func probability(upper: Double, lower: Double) -> Double {
        // Когда оба конца справа от нуля, вычитаем «хвосты»: разность двух чисел около 1 теряет знаки.
        lower > 0 ? logistic(-lower) - logistic(-upper) : logistic(upper) - logistic(lower)
    }

    private static func objective(_ point: [Double], _ x: [Double], _ y: [Int], _ width: Int,
                                  _ ridge: Double) -> Double {
        var sum = 0.0
        for row in y.indices {
            let (upper, lower) = bounds(point, x, row, y[row], width)
            let p = probability(upper: upper, lower: lower)
            guard p > 0 else { return .infinity }
            sum -= log(p)
        }
        for j in 0..<width { sum += ridge / 2 * point[2 + j] * point[2 + j] }
        return sum
    }

    /// Первые (`gradient`) и вторые (`hessian`) производные целевой функции в точке `point`.
    /// По ним метод Ньютона делает шаг: заменяет функцию параболоидом и идёт в его нижнюю точку.
    ///
    /// Вероятность отметки P = σ(a) − σ(b): a верхняя граница класса минус η, b нижняя.
    /// Обозначения: f = σ′ = σ(1 − σ), f′ = f·(1 − 2σ).
    /// - ga, gb: первые производные ln P по a и b: f(a)/P и −f(b)/P.
    /// - haa, hbb, hab: вторые: f′(a)/P − ga², −f′(b)/P − gb², −ga·gb.
    /// - va, vb: производные самих a и b по параметрам θ₀, θ₁, β₁, β₂ (каждая 1, 0 или −x).
    ///
    /// Правило сложной функции: производная ln P по параметру i равна ga·va[i] + gb·vb[i].
    /// Ищем минимум, поэтому всё входит с минусом; в конце добавляется штраф λ.
    private static func derivatives(_ point: [Double], _ x: [Double], _ y: [Int], _ width: Int,
                                    _ ridge: Double, _ gradient: inout [Double], _ hessian: inout [Double]) {
        let size = 2 + width
        for i in gradient.indices { gradient[i] = 0 }
        for i in hessian.indices { hessian[i] = 0 }
        var va = [Double](repeating: 0, count: size)
        var vb = va
        for row in y.indices {
            let label = y[row]
            let (upper, lower) = bounds(point, x, row, label, width)
            let p = probability(upper: upper, lower: lower)
            let fa = upper.isFinite ? logistic(upper) * logistic(-upper) : 0
            let fb = lower.isFinite ? logistic(lower) * logistic(-lower) : 0
            // f' = f·(1 − 2σ).
            let da = upper.isFinite ? fa * (1 - 2 * logistic(upper)) : 0
            let db = lower.isFinite ? fb * (1 - 2 * logistic(lower)) : 0
            let ga = fa / p
            let gb = -fb / p
            let haa = da / p - ga * ga
            let hbb = -db / p - gb * gb
            let hab = -ga * gb
            va[0] = label == 0 ? 1 : 0
            va[1] = label == 1 ? 1 : 0
            vb[0] = label == 1 ? 1 : 0
            vb[1] = label == 2 ? 1 : 0
            for j in 0..<width {
                let v = x[row * width + j]
                va[2 + j] = label == 2 ? 0 : -v
                vb[2 + j] = label == 0 ? 0 : -v
            }
            for i in 0..<size {
                gradient[i] -= ga * va[i] + gb * vb[i]
                for k in 0..<size {
                    hessian[i * size + k] -= haa * va[i] * va[k] + hbb * vb[i] * vb[k]
                        + hab * (va[i] * vb[k] + vb[i] * va[k])
                }
            }
        }
        for j in 0..<width {
            gradient[2 + j] += ridge * point[2 + j]
            hessian[(2 + j) * size + 2 + j] += ridge
        }
    }

    /// Решение системы A·s = b исключением Гаусса с выбором главного элемента.
    private static func solve(_ matrix: [Double], _ right: [Double]) -> [Double]? {
        let n = right.count
        var a = matrix
        var b = right
        for column in 0..<n {
            var pivot = column
            for row in (column + 1)..<n where abs(a[row * n + column]) > abs(a[pivot * n + column]) { pivot = row }
            guard abs(a[pivot * n + column]) > 1e-300 else { return nil }
            if pivot != column {
                for k in 0..<n { a.swapAt(pivot * n + k, column * n + k) }
                b.swapAt(pivot, column)
            }
            for row in (column + 1)..<n {
                let factor = a[row * n + column] / a[column * n + column]
                for k in column..<n { a[row * n + k] -= factor * a[column * n + k] }
                b[row] -= factor * b[column]
            }
        }
        var result = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = b[row]
            for k in (row + 1)..<n { sum -= a[row * n + k] * result[k] }
            result[row] = sum / a[row * n + row]
        }
        return result.allSatisfy(\.isFinite) ? result : nil
    }
}

enum ResearchStatistics {
    /// Корреляция Спирмена: корреляция Пирсона рангов, у равных значений средний ранг.
    /// nil: разная длина, меньше двух значений, нечисловое значение, постоянный ряд.
    static func spearman(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, a.count >= 2, a.allSatisfy(\.isFinite), b.allSatisfy(\.isFinite) else { return nil }
        let x = ranks(a)
        let y = ranks(b)
        let mean = Double(a.count + 1) / 2
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in x.indices {
            xy += (x[i] - mean) * (y[i] - mean)
            xx += (x[i] - mean) * (x[i] - mean)
            yy += (y[i] - mean) * (y[i] - mean)
        }
        guard xx > 0, yy > 0 else { return nil }
        return xy / (xx * yy).squareRoot()
    }

    private static func ranks(_ values: [Double]) -> [Double] {
        let order = values.indices.sorted { values[$0] < values[$1] }
        var result = [Double](repeating: 0, count: values.count)
        var start = 0
        while start < order.count {
            var end = start
            while end + 1 < order.count && values[order[end + 1]] == values[order[start]] { end += 1 }
            let rank = Double(start + end) / 2 + 1
            for i in start...end { result[order[i]] = rank }
            start = end + 1
        }
        return result
    }

    /// Автокорреляция с шагом 1, «смещённая» оценка (Bretherton 1999). Постоянный ряд: 0.
    static func lagOneAutocorrelation(_ x: [Double]) -> Double {
        guard x.count >= 2 else { return 0 }
        let mean = x.reduce(0, +) / Double(x.count)
        let squares = x.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        guard squares > 0 else { return 0 }
        var products = 0.0
        for i in 1..<x.count { products += (x[i - 1] - mean) * (x[i] - mean) }
        return products / squares
    }

    /// Сколько независимых наблюдений в двух рядах с памятью. Отрицательное произведение
    /// не даёт права считать, что наблюдений больше, чем есть.
    static func effectiveCount(n: Int, r1: Double, r2: Double) -> Double {
        let product = r1 * r2
        guard product > 0 else { return Double(n) }
        return Double(n) * (1 - product) / (1 + product)
    }

    /// Интервал 95 % через преобразование Фишера с поправкой Бонетта и Райта.
    static func spearmanInterval(rho: Double, effectiveCount: Double) -> ClosedRange<Double>? {
        guard effectiveCount > 3, abs(rho) < 1 else { return nil }
        let half = 1.96 * ((1 + rho * rho / 2) / (effectiveCount - 3)).squareRoot()
        return tanh(atanh(rho) - half)...tanh(atanh(rho) + half)
    }

    /// Остатки y от прямой наименьших квадратов по x.
    static func linearResiduals(x: [Double], y: [Double]) -> [Double]? {
        guard x.count == y.count, x.count >= 2, x.allSatisfy(\.isFinite), y.allSatisfy(\.isFinite) else { return nil }
        let meanX = x.reduce(0, +) / Double(x.count)
        let meanY = y.reduce(0, +) / Double(y.count)
        var xy = 0.0, xx = 0.0
        for i in x.indices {
            xy += (x[i] - meanX) * (y[i] - meanY)
            xx += (x[i] - meanX) * (x[i] - meanX)
        }
        guard xx > 0 else { return nil }
        let slope = xy / xx
        return x.indices.map { y[$0] - meanY - slope * (x[$0] - meanX) }
    }

    /// Эффективное число наблюдений упорядоченного ответа (Harrell): m = n − Σn_i³/n².
    static func ordinalEffectiveSize(_ counts: [Int]) -> Double {
        let n = Double(counts.reduce(0, +))
        guard n > 0 else { return 0 }
        let cubes = counts.reduce(0.0) { $0 + pow(Double($1), 3) }
        return n - cubes / (n * n)
    }

    /// Перемешивание Фишера и Йетса. Своё, потому что Swift не обещает одинаковый результат
    /// `shuffled(using:)` в разных версиях, а отчёт обязан повторяться.
    static func shuffle<T>(_ items: inout [T], using random: inout SeededRandom) {
        guard items.count > 1 else { return }
        for i in stride(from: items.count - 1, to: 0, by: -1) {
            items.swapAt(i, Int(random.next() % UInt64(i + 1)))
        }
    }
}

/// Одно условие минимума данных: «есть X из Y».
struct Requirement: Equatable, Sendable {
    var name: String
    var have: Double
    var need: Double
    var met: Bool { have >= need }
}
