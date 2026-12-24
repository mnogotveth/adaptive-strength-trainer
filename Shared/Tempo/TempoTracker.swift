import Foundation

/// Итог разбора записи подхода: счёт повторений и темп.
struct TempoRecord: Sendable, Equatable {
    let reps: RepAnalysis
    /// Отметки повторений (середина опускания), с.
    let marks: [Double]
    /// Сколько отметок поставлено запасным способом (по времени горба).
    let fallbackMarkCount: Int
    /// Сколько отметок подтверждено позже maxConfirmationDelay: их время может быть неверным.
    let lateMarkCount: Int
    let tempo: TempoAnalysis

    /// Все отметки обычные: нет ни запасных, ни поздних. Если false, темп подхода менее
    /// надёжен (опускание на границе видимости датчика, обрыв записи). Обратное неверно:
    /// true не гарантирует точных отметок (резкий подъём с медленным опусканием, разрыв
    /// в замерах, обрыв в паузе наверху: docs/defense/tempo.md, ограничения).
    var hasOnlyRegularMarks: Bool {
        fallbackMarkCount == 0 && lateMarkCount == 0
    }
}

/// Ставит отметку времени на каждое засчитанное повторение и считает по ним темп.
///
/// Отметка повторения: момент наибольшей скорости опускания (середина опускания).
/// У приседа и жима лёжа (старт сверху) опускание это уход от старта, отметка приходит
/// событием departure перед засчитанным горбом. У становой и жима стоя (старт снизу)
/// опускание это возврат, отметка приходит событием returning после засчитанного горба.
/// Почему опускание: подъём к отказу слабеет до порогов, а опускание остаётся сильным.
///
/// Счёт ведёт RepCounter, сюда приходит его сигнал и закрывшиеся горбы:
///
///     let hump = counter.process(sample)
///     if let point = counter.lastSignal {
///         tempo.process(time: point.time, signal: point.value, closedHump: hump)
///     }
///     // конец подхода:
///     tempo.finish(closedHump: counter.finish())
struct TempoTracker: Sendable {
    let exercise: Exercise
    let parameters: TempoParameters
    /// Отметки повторений, с, по возрастанию. У старта снизу последняя может уточниться.
    private(set) var marks: [Double] = []
    /// Сколько засчитанных горбов получено.
    private(set) var countedRepCount = 0
    /// Сколько отметок поставлено запасным способом: события у повторения не было, взято
    /// время горба. Так бывает, если запись оборвалась до середины последнего опускания
    /// или сигнал опускания вообще не ушёл за порог до следующего повторения. Медленное
    /// опускание чаще даёт не запасную, а позднюю отметку (lateMarkCount).
    private(set) var fallbackMarkCount = 0
    /// Сколько отметок подтверждено позже maxConfirmationDelay после пересечения нуля.
    ///
    /// Зачем. При очень медленном опускании (на синтетике от 3,5–4 с) его разгон не
    /// дотягивает до порога, и трекер пиков берёт пересечение нуля до опускания: в паузе
    /// или на шуме. Подтверждает его уже следующая сильная фаза, через секунды. Событие
    /// приходит, запасной отметки нет, а время отметки уезжает на 2–3 с. Отличить такое
    /// событие от верного, но подтверждённого поздно, нельзя, поэтому время не меняется,
    /// а отметка считается: по счётчику видно, что темп подхода менее надёжен.
    ///
    /// Чего признак не ловит. После резкого подъёма (на синтетике 0,5–0,8 с) эхо фильтра
    /// подтверждает пересечение нуля в конце подъёма сразу, а настоящее событие медленного
    /// опускания (от 3,0 с) не приходит: его разгон слабее относительного порога взвода.
    /// Отметка стоит раньше истинной на секунды, поздней и запасной не считается
    /// (docs/defense/tempo.md, ограничения).
    var lateMarkCount: Int {
        markIsLate.filter { $0 }.count
    }

    /// Темп по отметкам на этот момент.
    var analysis: TempoAnalysis {
        TempoAnalyzer.analyze(marks: marks, parameters: parameters)
    }

    private var speedPeaks: SpeedPeakTracker
    /// Для каждой отметки: поздняя ли она. Той же длины, что marks.
    private var markIsLate: [Bool] = []
    /// Старт сверху: последнее событие departure.
    private var lastDeparture: (time: Double, isLate: Bool)?
    /// Старт снизу: повторение засчитано, ждём его событие returning.
    private var hasOpenRep = false
    /// Старт снизу: у открытого повторения отметка уже стоит (может уточниться).
    private var openRepHasMark = false
    /// Старт снизу: запасная отметка открытого повторения, конец последнего горба его группы.
    private var fallbackTime = 0.0

    init(exercise: Exercise, parameters: TempoParameters = .default) {
        precondition(parameters.isValid, "Неверные параметры темпа")
        self.exercise = exercise
        self.parameters = parameters
        speedPeaks = SpeedPeakTracker(parameters: parameters)
    }

    /// Один принятый счётчиком замер: точка сигнала детектора и горб, закрывшийся на нём.
    ///
    /// Сначала обрабатывается горб, потом точка сигнала: у старта снизу горб дальней
    /// точки закрывается на том же замере или раньше, чем приходит событие returning
    /// этого повторения. В обратном порядке событие досталось бы прошлому повторению.
    mutating func process(time: Double, signal: Double, closedHump: Hump?) {
        if let closedHump {
            handle(closedHump)
        }
        guard let event = speedPeaks.process(time: time, value: signal) else { return }
        switch (exercise.startPosition, event) {
        case let (.top, .departure(eventTime)):
            lastDeparture = (eventTime, isLate(eventTime, confirmedAt: time))
        case let (.bottom, .returning(eventTime)):
            guard hasOpenRep else { return }
            let late = isLate(eventTime, confirmedAt: time)
            if openRepHasMark {
                // Последнее событие побеждает: первое могло быть эхом фильтра после
                // резкого торможения подъёма (в паузе наверху, до самого опускания).
                marks[marks.count - 1] = eventTime
                markIsLate[markIsLate.count - 1] = late
            } else {
                marks.append(eventTime)
                markIsLate.append(late)
                openRepHasMark = true
            }
        case (.top, .returning), (.bottom, .departure):
            // Середина подъёма: для отметки не нужна.
            break
        }
    }

    /// Конец подхода: горб, закрытый RepCounter.finish(), и запасная отметка для
    /// повторения, которое осталось без события. После вызова marks.count == countedRepCount.
    mutating func finish(closedHump: Hump?) {
        if let closedHump {
            handle(closedHump)
        }
        closeOpenRep()
    }

    /// Возвращает трекер в начальное состояние с теми же упражнением и параметрами.
    mutating func reset() {
        self = TempoTracker(exercise: exercise, parameters: parameters)
    }

    /// Разбор записи целиком тем же путём, что на часах.
    static func analyze(_ samples: [MotionSample], exercise: Exercise,
                        counterParameters: RepCounterParameters = .default,
                        parameters: TempoParameters = .default) -> TempoRecord {
        // Счёт по стартовой точке (только для сравнений в самотесте счётчика) меняет знак
        // сигнала, и события поменялись бы местами: такой режим темп не поддерживает.
        precondition(counterParameters.countedTurnOverride == nil
                     || counterParameters.countedTurnOverride == exercise.countedTurn,
                     "Темп считается только при счёте по дальней от старта точке")
        var counter = RepCounter(exercise: exercise, parameters: counterParameters)
        var tempo = TempoTracker(exercise: exercise, parameters: parameters)
        var humps: [Hump] = []
        for sample in samples {
            let hump = counter.process(sample)
            if let hump {
                humps.append(hump)
            }
            if let point = counter.lastSignal {
                tempo.process(time: point.time, signal: point.value, closedHump: hump)
            }
        }
        let last = counter.finish()
        if let last {
            humps.append(last)
        }
        tempo.finish(closedHump: last)
        let reps = RepAnalysis(count: counter.count, repTimes: counter.repTimes, humps: humps,
                               skippedSampleCount: counter.skippedSampleCount)
        return TempoRecord(reps: reps, marks: tempo.marks, fallbackMarkCount: tempo.fallbackMarkCount,
                           lateMarkCount: tempo.lateMarkCount, tempo: tempo.analysis)
    }

    // MARK: - Внутреннее

    /// Событие подтверждено (сигнал ушёл за порог) слишком поздно после пересечения нуля.
    private func isLate(_ eventTime: Double, confirmedAt time: Double) -> Bool {
        time - eventTime > parameters.maxConfirmationDelay
    }

    private mutating func handle(_ hump: Hump) {
        switch exercise.startPosition {
        case .top:
            // Опускание уже позади: отметка окончательна в момент засчитывания.
            guard hump.outcome == .counted else { return }
            countedRepCount += 1
            if let departure = lastDeparture, departure.time > (marks.last ?? -.infinity) {
                marks.append(departure.time)
                markIsLate.append(departure.isLate)
            } else {
                // Нового события не было: начало горба, ближайшее по смыслу время,
                // которое есть.
                marks.append(hump.startTime)
                markIsLate.append(false)
                fallbackMarkCount += 1
            }
        case .bottom:
            if hump.outcome == .counted {
                closeOpenRep()
                countedRepCount += 1
                hasOpenRep = true
                openRepHasMark = false
                fallbackTime = hump.endTime
            } else if hasOpenRep, !openRepHasMark {
                // Вторая половина того же разворота (разгон опускания): её конец ближе
                // к середине опускания, чем конец первой.
                fallbackTime = hump.endTime
            }
        }
    }

    /// Старт снизу: если открытое повторение осталось без события, ставит запасную отметку.
    private mutating func closeOpenRep() {
        if hasOpenRep, !openRepHasMark {
            marks.append(fallbackTime)
            markIsLate.append(false)
            fallbackMarkCount += 1
        }
        hasOpenRep = false
        openRepHasMark = false
    }
}
