import Foundation

/// Окна скользящей нормы и текущего значения в номерах дней относительно дня D.
///
/// Окно текущего значения: `currentDays` дней, последний день `−currentEndOffset`.
/// Окно нормы: `normDays` дней сразу перед ним. Окна не пересекаются: если норма включает
/// текущую неделю, настоящее падение само тянет норму вниз и раздувает SD, сигнал слабеет.
/// Так же в исследованиях норму считали за отдельный предшествующий период (C1).
struct BaselineWindow: Sendable, Equatable {
    var currentDays: Int
    var currentEndOffset: Int
    /// Меньше стольких дней со значениями в окне текущего значения: статус `tooFewRecent`.
    var minCurrentDays: Int
    var normDays: Int
    /// Меньше стольких дней со значениями в окне нормы: статус `calibrating` (норма набирается).
    var minNormDays: Int

    /// currentDays ≥ 1; currentEndOffset ≥ 0; 1 ≤ minCurrentDays ≤ currentDays;
    /// normDays ≥ 2; 2 ≤ minNormDays ≤ normDays (SD считается минимум по двум значениям).
    var isValid: Bool {
        currentDays >= 1 && currentEndOffset >= 0
            && minCurrentDays >= 1 && minCurrentDays <= currentDays
            && normDays >= 2 && minNormDays >= 2 && minNormDays <= normDays
    }

    /// −(currentEndOffset + currentDays − 1) … −currentEndOffset.
    var currentRange: ClosedRange<Int> {
        -(currentEndOffset + currentDays - 1) ... -currentEndOffset
    }

    /// −(currentEndOffset + currentDays + normDays − 1) … −(currentEndOffset + currentDays).
    var normRange: ClosedRange<Int> {
        -(currentEndOffset + currentDays + normDays - 1) ... -(currentEndOffset + currentDays)
    }
}

/// Состояние нормы. Проверки идут по порядку, первая сработавшая побеждает.
enum BaselineStatus: String, Sendable, Codable, Equatable, CaseIterable {
    /// Норма и текущее значение есть, отклонение посчитано.
    case ready
    /// Дней в норме меньше `minNormDays`: норма ещё набирается.
    case calibrating
    /// Дней в окне текущего значения меньше `minCurrentDays`.
    case tooFewRecent
    /// SD нормы почти ноль: разброса нет, данные испорчены, отклонение было бы огромным.
    case flatNorm
}

/// Личная норма и текущее значение одного показателя. Общий расчёт для вариабельности и пульса покоя.
struct RollingBaseline: Sendable, Codable, Equatable {
    /// Сколько дней со значениями попало в окно нормы.
    let normDays: Int
    /// nil, если дней в норме 0.
    let normMean: Double?
    /// Выборочное отклонение (делитель N − 1). nil, если дней в норме меньше 2.
    let normSD: Double?
    /// Сколько дней со значениями попало в окно текущего значения.
    let currentDays: Int
    /// nil, если дней в окне текущего значения 0.
    let currentMean: Double?
    /// (currentMean − normMean) / normSD, в долях SD; только при status == .ready.
    let deviationSD: Double?
    let status: BaselineStatus

    /// SD нормы меньше этого (в единицах значения) считается нулевым. Допуск, а не `== 0`:
    /// у 14 одинаковых значений 4,1 среднее выходит 4,1000000000000005, а SD около 9e-16.
    /// Настоящие дневные значения различаются на сотые и десятые доли, 1e-9 на много порядков меньше.
    static let flatTolerance = 1e-9

    /// Ключи: номера дней относительно D. Значения вне обоих окон не используются,
    /// нечисловые пропускаются. Пропуски дней ничем не заполняются: считаются только дни со значением.
    static func compute(dailyValues: [Int: Double], window: BaselineWindow) -> RollingBaseline {
        precondition(window.isValid, "Неверное окно нормы")
        let normRange = window.normRange
        let currentRange = window.currentRange

        // Ключи по порядку: порядок обхода словаря в Swift меняется от запуска к запуску,
        // а от порядка сложения зависят последние знаки суммы. Так результат повторяется.
        var norm: [Double] = []
        var current: [Double] = []
        for day in dailyValues.keys.sorted() {
            guard let value = dailyValues[day], value.isFinite else { continue }
            if normRange.contains(day) { norm.append(value) }
            if currentRange.contains(day) { current.append(value) }
        }

        let normMean = mean(norm)
        // SD в два прохода (сначала среднее): нет потери точности на вычитании больших близких сумм.
        // Делитель N − 1: норма это выборка дней, а не все дни вообще.
        var normSD: Double?
        if let normMean, norm.count >= 2 {
            let squares = norm.reduce(0) { $0 + ($1 - normMean) * ($1 - normMean) }
            normSD = (squares / Double(norm.count - 1)).squareRoot()
        }
        let currentMean = mean(current)

        let status: BaselineStatus
        if norm.count < window.minNormDays {
            status = .calibrating
        } else if current.count < window.minCurrentDays {
            status = .tooFewRecent
        } else if let normSD, normSD < flatTolerance {
            status = .flatNorm
        } else {
            status = .ready
        }

        var deviation: Double?
        if status == .ready, let normMean, let normSD, let currentMean {
            deviation = (currentMean - normMean) / normSD
        }

        return RollingBaseline(
            normDays: norm.count,
            normMean: normMean,
            normSD: normSD,
            currentDays: current.count,
            currentMean: currentMean,
            deviationSD: deviation,
            status: status
        )
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
