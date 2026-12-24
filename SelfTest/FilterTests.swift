import Foundation

/// Проверки фильтра Баттерворта на искусственных сигналах,
/// для которых правильный ответ известен из теории.
func runFilterTests(_ t: TestRunner) {
    let fs = 100.0  // частота замеров на часах, Гц
    let fc = 1.5    // частота среза, Гц
    let filter = ButterworthLowPass(cutoffHz: fc, sampleRateHz: fs)

    t.section("Фильтр: коэффициенты")
    t.info("b0=\(fmt(filter.b0, 8))  b1=\(fmt(filter.b1, 8))  b2=\(fmt(filter.b2, 8))")
    t.info("a1=\(fmt(filter.a1, 8))  a2=\(fmt(filter.a2, 8))")
    // На нулевой частоте (постоянный сигнал) фильтр нижних частот должен
    // пропускать сигнал без изменений: усиление (b0+b1+b2)/(1+a1+a2) = 1.
    let dcGain = (filter.b0 + filter.b1 + filter.b2) / (1 + filter.a1 + filter.a2)
    t.checkClose(dcGain, 1, tolerance: 1e-12, "усиление на 0 Гц")
    // Рекурсивный фильтр устойчив, если его полюсы внутри единичного круга.
    // Для биквада это условие: |a2| < 1 и |a1| < 1 + a2.
    t.check(abs(filter.a2) < 1 && abs(filter.a1) < 1 + filter.a2,
            "фильтр устойчив: полюсы внутри единичного круга")

    t.section("Фильтр: во сколько раз меняется амплитуда синусоиды")
    t.info("Сравниваются три числа: теоретическая формула Баттерворта,")
    t.info("расчёт по коэффициентам и реальный прогон синусоиды через фильтр.")
    for f in [0.3, 0.5, 1.0, 1.5, 3.0, 5.0, 10.0, 20.0] {
        let theory = butterworthGain(f, cutoffHz: fc, sampleRateHz: fs)
        let fromCoefficients = filter.response(atHz: f).gain
        let measured = measureSine(frequencyHz: f, cutoffHz: fc, sampleRateHz: fs).amplitude
        let ok = abs(fromCoefficients - theory) < 1e-9 && abs(measured - theory) < 1e-6
        t.check(ok, "\(fmt(f)) Гц: формула \(fmt(theory)), коэффициенты \(fmt(fromCoefficients)), прогон \(fmt(measured))")
    }
    // На частоте среза амплитуда должна упасть ровно в √2 раз (−3 дБ).
    t.checkClose(filter.response(atHz: fc).gain, 1 / 2.0.squareRoot(), tolerance: 1e-12,
                 "на частоте среза амплитуда × 1/√2")

    t.section("Фильтр: задержка")
    let slow = 0.5  // Гц, темп примерно одно повторение за 2 с
    let measuredDelay = -measureSine(frequencyHz: slow, cutoffHz: fc, sampleRateHz: fs).phase / (2 * Double.pi * slow)
    let theoryDelay = -filter.response(atHz: slow).phase / (2 * Double.pi * slow)
    t.checkClose(measuredDelay, theoryDelay, tolerance: 1e-6, "задержка на 0,5 Гц в секундах, прогон и теория")
    t.check(measuredDelay > 0.12 && measuredDelay < 0.18,
            "задержка около 0,15 с: \(fmt(measuredDelay, 3)) с")

    t.section("Фильтр: повторения плюс шум")
    var rng = SeededRandom(seed: 42)
    let n = Int(30 * fs)  // 30 секунд записи
    // Полезное движение: одно повторение каждые 2,5 с (0,4 Гц).
    let reps = (0..<n).map { i in sin(2 * Double.pi * 0.4 * Double(i) / fs) }
    // Шум: вибрация 8 Гц плюс случайное дрожание.
    let noise = (0..<n).map { i in 0.5 * sin(2 * Double.pi * 8 * Double(i) / fs) + rng.gaussian(sigma: 0.3) }
    let filteredReps = ButterworthLowPass.filter(reps, cutoffHz: fc, sampleRateHz: fs)
    let filteredNoise = ButterworthLowPass.filter(noise, cutoffHz: fc, sampleRateHz: fs)
    let skip = Int(5 * fs)  // первые 5 с не учитываем: фильтр «разгоняется» с нуля
    let repsKept = rms(filteredReps[skip...]) / rms(reps[skip...])
    let noiseLeft = rms(filteredNoise[skip...]) / rms(noise[skip...])
    t.check(repsKept > 0.95, "движение повторений сохранено: \(fmt(repsKept * 100, 3)) % амплитуды")
    t.check(noiseLeft < 0.2, "шум ослаблен: осталось \(fmt(noiseLeft * 100, 3)) %")
    // Фильтр линейный: отфильтровать сумму — то же, что сложить отфильтрованные части.
    // Поэтому полезный сигнал и шум выше можно было проверять по отдельности.
    let mixed = zip(reps, noise).map(+)
    let filteredMixed = ButterworthLowPass.filter(mixed, cutoffHz: fc, sampleRateHz: fs)
    let sumOfParts = zip(filteredReps, filteredNoise).map(+)
    let maxDiff = zip(filteredMixed, sumOfParts).map { abs($0 - $1) }.max() ?? 0
    t.check(maxDiff < 1e-12, "фильтр линейный: расхождение \(fmt(maxDiff, 2))")

    t.section("Фильтр: поотсчётно и целой записью")
    var streaming = ButterworthLowPass(cutoffHz: fc, sampleRateHz: fs)
    let streamed = mixed.map { streaming.process($0) }
    t.check(streamed == filteredMixed, "поотсчётная обработка (как на часах) совпадает с обработкой массива")
    streaming.reset()
    let again = mixed.map { streaming.process($0) }
    t.check(again == streamed, "после reset() фильтр работает как новый")

    runFilterEchoTests(t, filter: filter)
}

/// Эхо фильтра после импульса и шумовое усиление. Эти свойства нужны детектору
/// повторений: эхо задаёт относительный порог, шумовое усиление задаёт порог входа.
private func runFilterEchoTests(_ t: TestRunner, filter: ButterworthLowPass) {
    let fs = filter.sampleRateHz
    let fc = filter.cutoffHz

    t.section("Фильтр: эхо после импульса")
    t.info("После короткого толчка выход фильтра 2-го порядка проходит через ноль")
    t.info("и даёт выброс обратного знака («эхо»). Его глубина относительно пика:")
    // Аналоговый прототип: коэффициент затухания ζ = 1/√2, соседние экстремумы
    // затухающей синусоиды относятся как e^(−πζ/√(1−ζ²)) = e^(−π).
    let analogRatio = exp(-Double.pi)
    // Цифровой фильтр: полюсы z = r·e^(±jθ), r = √a2, cos θ = −a1/(2r).
    // За полпериода (π/θ отсчётов) колебание затухает в r^(π/θ) раз.
    let r = filter.a2.squareRoot()
    let theta = acos(-filter.a1 / (2 * r))
    let digitalRatio = pow(r, Double.pi / theta)
    t.info("теория: e^(−π) = \(fmt(analogRatio)), по полюсам цифрового фильтра r^(π/θ) = \(fmt(digitalRatio))")

    let duration = Int(5 * fs)
    var impulse = [Double](repeating: 0, count: duration)
    impulse[0] = 1
    let impulseEcho = measureEcho(impulse, filter: filter)
    // Допуск 0,002: билинейное преобразование сдвигает полюс относительно аналогового
    // прототипа на доли процента, плюс выборочные экстремумы отличаются от непрерывных
    // на шаг 0,01 с.
    t.checkClose(impulseEcho.ratio, analogRatio, tolerance: 0.002, "импульс: глубина эха / пик")

    for width in [0.05, 0.1, 0.2, 0.5, 1.0, 2.0] {
        let m = Int((width * fs).rounded()) + 1
        var pulse = [Double](repeating: 0, count: 10)
        pulse += (0..<m).map { sin(Double.pi * (Double($0) / Double(m - 1))) }
        pulse += [Double](repeating: 0, count: duration)
        let echo = measureEcho(pulse, filter: filter)
        t.check(echo.ratio <= analogRatio + 0.002,
                "полуволна \(fmt(width)) с: эхо \(fmt(echo.ratio * 100, 3)) % пика (не больше \(fmt((analogRatio + 0.002) * 100, 3)) %), дно эха через \(fmt(echo.delay, 3)) с после пика")
    }

    t.section("Фильтр: групповая задержка")
    // Групповая задержка τ(f) = −dφ/dω: на сколько секунд запаздывает огибающая
    // (горб) частоты f. Считается по фазе из коэффициентов, производная численно.
    func groupDelay(_ f: Double) -> Double {
        let h = 1e-4
        let dPhase = filter.response(atHz: f + h).phase - filter.response(atHz: f - h).phase
        return -dPhase / (2 * Double.pi * 2 * h)
    }
    let delays = stride(from: 0.01, through: 5.0, by: 0.01).map { (f: $0, delay: groupDelay($0)) }
    let slowest = delays.max { $0.delay < $1.delay } ?? (f: 0, delay: .nan)
    // Аналоговый прототип на нулевой частоте: √2/(2π·fc).
    let analogDelayAtZero = 2.0.squareRoot() / (2 * Double.pi * fc)
    t.info("на 0,01 Гц \(fmt(delays[0].delay, 3)) с (аналоговый прототип на 0 Гц √2/(2π·fc) = \(fmt(analogDelayAtZero, 3)) с)")
    // Запас 0,2 с в окнах повторений самотеста подсчёта опирается на это число.
    t.check(slowest.delay < 0.2,
            "наибольшая групповая задержка на 0,01–5 Гц: \(fmt(slowest.delay, 3)) с на \(fmt(slowest.f, 3)) Гц (меньше 0,2 с)")

    t.section("Фильтр: шумовое усиление")
    // Белый шум после фильтра: σ_выход = σ_вход · √Σh², h — импульсная характеристика.
    // Теория для аналогового Баттерворта n-го порядка: шумовая полоса
    // B = fc·(π/2n)/sin(π/2n), для n = 2 это 1,111·fc; усиление √(2B/fs).
    let bandwidth = fc * (Double.pi / 4) / sin(Double.pi / 4)
    let theoryGain = (2 * bandwidth / fs).squareRoot()
    let measuredGain = filterNoiseGain(cutoffHz: fc, sampleRateHz: fs)
    t.info("шумовая полоса B = \(fmt(bandwidth)) Гц, теория √(2B/fs) = \(fmt(theoryGain))")
    // Допуск 0,001: цифровой фильтр отличается от аналогового прототипа на доли процента.
    t.checkClose(measuredGain, theoryGain, tolerance: 0.001, "√Σh² по 20 с импульсной характеристики")
}

/// Шумовое усиление фильтра √Σh² по 20 с импульсной характеристики.
/// Нужно и проверкам фильтра, и проверке шума в подсчёте повторений.
func filterNoiseGain(cutoffHz fc: Double, sampleRateHz fs: Double) -> Double {
    var impulse = [Double](repeating: 0, count: Int(20 * fs))
    impulse[0] = 1
    let h = ButterworthLowPass.filter(impulse, cutoffHz: fc, sampleRateHz: fs)
    return h.reduce(0) { $0 + $1 * $1 }.squareRoot()
}

/// Прогоняет сигнал через фильтр и измеряет первое отрицательное «эхо» после пика:
/// отношение его глубины к пику и время от пика до дна эха.
private func measureEcho(_ input: [Double], filter: ButterworthLowPass) -> (ratio: Double, delay: Double) {
    let output = ButterworthLowPass.filter(input, cutoffHz: filter.cutoffHz, sampleRateHz: filter.sampleRateHz)
    guard let peakIndex = output.indices.max(by: { output[$0] < output[$1] }) else { return (0, 0) }
    // Первый отрезок после пика, где выход ниже нуля.
    var i = peakIndex
    while i < output.count && output[i] >= 0 { i += 1 }
    var bottomIndex = i
    while i < output.count && output[i] < 0 {
        if output[i] < output[bottomIndex] { bottomIndex = i }
        i += 1
    }
    guard bottomIndex < output.count else { return (0, 0) }
    return (-output[bottomIndex] / output[peakIndex],
            Double(bottomIndex - peakIndex) / filter.sampleRateHz)
}

/// АЧХ цифрового фильтра Баттерворта 2-го порядка по формуле из теории:
/// |H(f)| = 1 / √(1 + (tan(π·f/fs) / tan(π·fc/fs))⁴).
/// Формула не использует коэффициенты b и a, поэтому проверяет их независимо.
private func butterworthGain(_ f: Double, cutoffHz fc: Double, sampleRateHz fs: Double) -> Double {
    let ratio = tan(Double.pi * f / fs) / tan(Double.pi * fc / fs)
    return 1 / (1 + pow(ratio, 4)).squareRoot()
}

/// Прогоняет через фильтр синусоиду амплитуды 1 и измеряет амплитуду и фазу на выходе.
///
/// Метод синхронного детектирования: выход умножается на sin и cos той же частоты
/// и суммируется. Окно — последние 10 с, в нём целое число периодов для всех частот
/// теста, поэтому посторонние слагаемые взаимно уничтожаются точно.
private func measureSine(frequencyHz f: Double, cutoffHz fc: Double, sampleRateHz fs: Double)
    -> (amplitude: Double, phase: Double)
{
    let total = Int(30 * fs)   // 30 с сигнала, первые 20 с фильтр успевает выйти на режим
    let window = Int(10 * fs)
    let w = 2 * Double.pi * f / fs
    let input = (0..<total).map { sin(w * Double($0)) }
    let output = ButterworthLowPass.filter(input, cutoffHz: fc, sampleRateHz: fs)
    var inPhase = 0.0
    var quadrature = 0.0
    for i in (total - window)..<total {
        inPhase += output[i] * sin(w * Double(i))
        quadrature += output[i] * cos(w * Double(i))
    }
    let amplitude = 2 * (inPhase * inPhase + quadrature * quadrature).squareRoot() / Double(window)
    return (amplitude, atan2(quadrature, inPhase))
}
