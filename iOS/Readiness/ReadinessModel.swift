// Модель готовности: порядок загрузки и состояние. Одна на приложение: её итог показывают
// и «Сегодня», и экран подробностей.
// Сама ничего не считает. Читает «Здоровье» через HealthDataReader, переводит
// образцы в типы Shared (ReadinessInput) и вызывает ReadinessCalculator.assess.
// Порогов, окон и формул индекса здесь нет. HealthKit не импортируется.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import Observation

@MainActor
@Observable
final class ReadinessModel {
    /// Ход чтения ударов: прочитано серий и сколько всего.
    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    let isHealthDataAvailable: Bool

    // Состояние полями, как в HealthCheckModel: при обновлении прежний итог
    // остаётся на экране, список с .refreshable не исчезает из иерархии.
    private(set) var outcome: ReadinessOutcome?
    private(set) var isLoading = false
    /// nil, пока число серий неизвестно (читаются списки).
    private(set) var progress: Progress?
    private(set) var authorizationError: String?
    /// Обновление прочитало не всё, поэтому на экране прежний полный итог.
    private(set) var refreshError: String?
    /// Человек уже однажды успешно считал готовность. До этого приложение само ничего не
    /// читает: окно разрешения «Здоровья» появляется лишь по кнопке.
    private(set) var calculatesItself = UserDefaults.standard.bool(forKey: ReadinessModel.calculatedKey)

    /// Начала тренировок из записей с часов: замеры после них в расчёт не идут.
    private var trainingStarts: [Date] = []
    /// Идущая загрузка: когда началась и какие тренировки знает. nil: не идёт.
    private var loading: (startedAt: Date, trainingStarts: [Date])?
    /// Когда закончилась последняя попытка и когда не удалась; nil во втором: удалась.
    private(set) var attemptedAt: Date?
    private var failedAt: Date?
    /// Новое пришло посреди загрузки: она его могла не увидеть, после неё нужна ещё одна.
    private var needsAnotherLoad = false
    /// В «Здоровье» есть то, чего итог не видел. Сначала true: после запуска неизвестно, что пришло
    /// с прошлого раза. Живёт в модели, а не в слежении: оно обрывается, когда приложение свернули.
    private var hasNewData = true
    /// Где остановилось слежение и с какого дня оно отбирает образцы.
    private var watched: (start: Date, anchor: HealthAnchor)?

    private let reader: HealthDataReader
    /// nil: только в памяти (демонстрационный режим).
    private let file: URL?

    init(reader: HealthDataReader = .shared, file: URL = ReadinessModel.defaultFile) {
        self.reader = reader
        self.file = file
        self.isHealthDataAvailable = HealthDataReader.isHealthDataAvailable
        restore()
    }

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("readiness.json")
    }

    /// Календарь с поясом на момент вызова. Не хранится: модель живёт, пока живо приложение,
    /// и после переезда день сравнивался бы по старому поясу. autoupdatingCurrent должен
    /// следить за сменой пояса (по документации; на телефоне не проверено), а копия по
    /// имени не даёт ему смениться посреди одной загрузки.
    nonisolated static func calendarNow() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: TimeZone.autoupdatingCurrent.identifier) ?? .current
        return calendar
    }

    /// Готовность, которой можно верить сейчас: вчерашний итог это «не рассчитана».
    /// «Вчера» считается по нынешнему поясу: если там, куда человек приехал, момент расчёта
    /// приходится на вчера, прошла ещё одна ночь и считать надо заново.
    func today(at now: Date) -> TodayReadiness {
        TodayReadiness(result: outcome?.result, startedAt: outcome?.startedAt, now: now, calendar: Self.calendarNow())
    }

    /// Приложение на экране, наступила полночь или пришла запись с часов: обновить, если пора.
    /// Загрузка помечается начатой сразу, до первого ожидания: задание для часов смотрит на это.
    func refreshIfNeeded(now: Date, trainingStarts: [Date]) {
        self.trainingStarts = trainingStarts
        // При запуске в фоне телефон мог быть заблокирован: файл и настройки тогда не прочитались.
        if outcome == nil { restore() }
        if !calculatesItself { calculatesItself = readConsent() }
        guard calculatesItself else { return }
        let calendar = Self.calendarNow()
        if let loading {
            // Новое, о чём сообщили посреди этой загрузки: слежение могло оборваться раньше паузы.
            if hasNewData || ReadinessRefresh.needsAnotherLoad(startedAt: loading.startedAt, knownTrainings: loading.trainingStarts,
                                                                trainingStarts: trainingStarts, now: now, calendar: calendar) {
                needsAnotherLoad = true
            }
            return
        }
        guard hasNewData || ReadinessRefresh.isNeeded(calculatesItself: calculatesItself, outcome: outcome,
                                                      failedAt: failedAt, trainingStarts: trainingStarts,
                                                      now: now, calendar: calendar) else { return }
        start()
    }

    /// Загрузка отдельной задачей: её не обрывает ни жест, ни конец слежения.
    private func start() {
        guard begin() else { return }
        Task { await finishLoading() }
    }

    /// Следит за новыми данными «Здоровья», пока задачу не отменят (приложение ушло с экрана).
    func watchForNewData() async {
        #if DEBUG
        if isDemo { return }
        #endif
        guard calculatesItself, isHealthDataAvailable else { return }
        let calendar = Self.calendarNow()
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        // Якорь действителен только с тем же отбором. В новый день слежение начинается заново,
        // а пришедшее до него прочитает первый расчёт дня.
        let anchor = watched.flatMap { $0.start == yesterday ? $0.anchor : nil }
        var pause: Task<Void, Never>?
        for await update in reader.updates(since: yesterday, after: anchor) {
            watched = (yesterday, update.anchor)
            guard update.hasChanges else { continue }
            hasNewData = true
            // Образцы приходят пачкой: каждый новый сдвигает расчёт, и он один на всю пачку.
            // Отменяется только пауза: сама загрузка идёт отдельно.
            pause?.cancel()
            pause = Task {
                try? await Task.sleep(for: .seconds(ReadinessRefresh.settleDelay))
                guard !Task.isCancelled, hasNewData else { return }
                if isLoading { needsAnotherLoad = true } else { start() }
            }
        }
        // Ушли с экрана: hasNewData осталось, возврат обновит сразу.
        pause?.cancel()
    }

    /// Придержать ли задание для часов (`ReadinessRefresh.isAssignmentHeld`).
    func holdsAssignment(at now: Date) -> Bool {
        ReadinessRefresh.isAssignmentHeld(readiness: today(at: now), isComplete: outcome?.isComplete ?? false,
                                          isLoading: isLoading,
                                          calculatesItself: calculatesItself && isHealthDataAvailable,
                                          attemptedAt: attemptedAt, now: now, calendar: Self.calendarNow())
    }

    private static let calculatedKey = "readinessCalculatedOnce"

    #if DEBUG
    /// Демонстрационный режим: готовый итог, «Здоровье» не читается.
    private var isDemo = false

    init(demoOutcome: ReadinessOutcome?, isAvailable: Bool = true, progress: Progress? = nil, accessError: String? = nil) {
        reader = .shared
        file = nil
        // Настоящая отметка в демонстрации ни при чём: задание не должно ждать расчёта.
        calculatesItself = false
        isHealthDataAvailable = isAvailable
        outcome = demoOutcome
        isLoading = progress != nil
        self.progress = progress
        authorizationError = accessError
        isDemo = true
    }
    #endif

    /// Расчёт по кнопке или жесту: считает всегда, даже если итог свежий.
    func load() async {
        guard begin() else { return }
        await finishLoading()
    }

    /// Отмечает начало загрузки. false: загрузка уже идёт или читать нечего.
    private func begin() -> Bool {
        #if DEBUG
        if isDemo { return false }
        #endif
        guard isHealthDataAvailable, !isLoading else { return false }
        isLoading = true
        progress = nil
        noteStart()
        return true
    }

    /// Сразу при начале, а не внутри задачи: полночь или запись с часов могут прийти раньше неё.
    private func noteStart() {
        loading = (Date(), trainingStarts)
        needsAnotherLoad = false
        hasNewData = false
    }

    private func finishLoading() async {
        var isDone = await readAndAssess()
        while needsAnotherLoad && !Task.isCancelled {
            noteStart()
            progress = nil
            isDone = await readAndAssess()
        }
        loading = nil
        isLoading = false
        progress = nil
        attemptedAt = Date()
        failedAt = isDone ? nil : attemptedAt
    }

    /// true: появился новый итог, хотя бы и неполный.
    private func readAndAssess() async -> Bool {
        do {
            // Тот же набор типов, что у экрана «Здоровье»: второго окна не будет.
            try await reader.requestReadAuthorization()
            authorizationError = nil
        } catch {
            authorizationError = "Не удалось запросить доступ: \(HealthReadFailure(error).message)"
            return false
        }

        // Один список тренировок на всю загрузку: запись может прийти посреди неё.
        let trainingStarts = loading?.trainingStarts ?? self.trainingStarts
        // День D: момент начала. Для индекса вариабельность и пульс читаются за всю
        // историю окон, сон только за две последние ночи.
        let day = Date()
        // Один календарь на отбор серий и на расчёт, чтобы день замера везде
        // определялся одинаково.
        let calendar = Self.calendarNow()
        let reader = self.reader
        let historyStart = ReadinessCalculator.historyStart(for: day, calendar: calendar)
        let sleepStart = ReadinessInput.sleepHistoryStart(for: day, calendar: calendar)

        // По очереди, каждый раздел в своём Result: ошибка одного не ломает
        // другие, она даёт пустой вход и строку на экране.
        var readErrors: [String] = []
        func unwrap<Value>(_ result: Result<[Value], HealthReadFailure>, _ title: String) -> [Value] {
            switch result {
            case .success(let values):
                return values
            case .failure(let failure):
                readErrors.append("\(title): \(failure.message)")
                return []
            }
        }
        let seriesList = unwrap(await Self.capture { try await reader.heartbeatSeries(from: historyStart, to: day) },
                                "Серии ударов")
        let sdnnList = unwrap(await Self.capture {
            try await reader.heartRateVariabilitySDNN(from: historyStart, to: day)
        }, "SDNN")
        let restingList = unwrap(await Self.capture { try await reader.restingHeartRate(from: historyStart, to: day) },
                                 "Пульс покоя")
        let sleepList = unwrap(await Self.capture { try await reader.sleepSegments(from: sleepStart, to: day) },
                               "Сон")

        // Удары читаются только у серий, которые расчёт возьмёт (утренние, в
        // окнах вариабельности): чтение ударов самая дорогая часть загрузки.
        let chosen = ReadinessInput.seriesToRead(
            ReadinessInput.preferred(seriesList, origin: \.source.origin)
                .map { ReadinessInput.SeriesRef(id: $0.id, start: $0.start) },
            day: day, calendar: calendar, trainingStarts: trainingStarts)

        // Дальше чтение только для графиков и точек недели, отдельными запросами: вход индекса
        // и его счётчики остаются прежними, ошибка здесь готовность не портит.
        let extra = await readHistory(from: historyStart, day: day, calendar: calendar,
                                      hasSystemSeries: seriesList.contains { $0.source.origin != .other },
                                      sdnn: sdnnList, resting: restingList, sleep: sleepList)

        var outcomes: [ReadinessInput.SeriesOutcome] = []
        let total = chosen.count + extra.series.count
        progress = Progress(done: 0, total: total)
        guard await readBeats(of: chosen, into: &outcomes, total: total) else { return false }

        let (result, early, tally, lastHRV) = await Self.assess(
            seriesFound: seriesList.count,
            series: outcomes,
            sdnn: Self.samples(sdnnList), restingHeartRate: Self.samples(restingList), sleep: Self.spans(sleepList),
            day: day, calendar: calendar, trainingStarts: trainingStarts)

        // Удары лишних дней после индекса: в его вход и счётчики они попасть не должны.
        var historyOutcomes = outcomes
        guard await readBeats(of: extra.series, into: &historyOutcomes, total: total) else { return false }
        // Не прочитался целый раздел: прошлые зоны вышли бы не по тем данным, что видел человек.
        // Одна непрочитанная серия их не отменяет, как и индекс на сегодня, но о ней сказано.
        let history = await Self.history(result: result, series: historyOutcomes, extra: extra,
                                         canRebuildPastZones: readErrors.isEmpty && extra.errors.isEmpty,
                                         day: day, calendar: calendar, trainingStarts: trainingStarts)

        // Один и тот же сбой обычно роняет оба запроса раздела: повторять строку незачем.
        var historyErrors = readErrors + extra.errors.filter { !readErrors.contains($0) }
        let unread = historyOutcomes.filter { $0.report == nil }.count
        if unread > 0 { historyErrors.append("Не прочитано серий ударов: \(unread)") }

        // При отмене часть разделов пришла ошибкой отмены: итог из обрывков
        // хуже прежнего, новое обновление прочитает всё заново.
        guard !Task.isCancelled else { return false }
        let new = ReadinessOutcome(result: result, early: early, tally: tally, readErrors: readErrors,
                                   history: history, historyErrors: historyErrors, lastHRV: lastHRV,
                                   trainingStarts: trainingStarts, startedAt: day, computedAt: Date())
        guard ReadinessRefresh.shouldReplace(outcome, with: new, calendar: calendar) else {
            refreshError = "Обновить не удалось. \(new.incompleteReason ?? "")"
            return false
        }
        outcome = new
        refreshError = nil
        save(new)
        UserDefaults.standard.set(true, forKey: Self.calculatedKey)
        calculatesItself = true
        return true
    }

    private func readConsent() -> Bool {
        #if DEBUG
        if isDemo { return false }
        #endif
        return UserDefaults.standard.bool(forKey: Self.calculatedKey)
    }

    // MARK: - Файл итога

    private func restore() {
        // Не прочитался или от другой версии: это не потеря, итог посчитается заново.
        guard let file, case .loaded(let saved) = PlanJSON.load(ReadinessOutcome.self, at: file) else { return }
        outcome = saved
    }

    /// Ошибка записи не показывается: итог уже на экране, а после перезапуска посчитается снова.
    private func save(_ outcome: ReadinessOutcome) {
        guard var file else { return }
        try? PlanJSON.save(outcome, to: file)
        // Данные о здоровье: при блокировке файл закрыт, в резервную копию не попадает.
        // Каждый раз заново: запись подменяет файл целиком.
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    /// Читает удары серий по одной и двигает счётчик. false: загрузку отменили.
    private func readBeats(of series: [ReadinessInput.SeriesRef], into outcomes: inout [ReadinessInput.SeriesOutcome],
                           total: Int) async -> Bool {
        for item in series {
            // Отмена (экран ушёл, список с .refreshable пропал): загрузка
            // прекращается целиком, прежний итог остаётся.
            guard !Task.isCancelled else { return false }
            do {
                let report = try await Self.report(reader: reader, id: item.id)
                outcomes.append(ReadinessInput.SeriesOutcome(start: item.start, report: report))
            } catch is CancellationError {
                return false
            } catch {
                // Одна непрочитанная серия загрузку не останавливает: она
                // попадает в счётчик «не прочитано».
                outcomes.append(ReadinessInput.SeriesOutcome(start: item.start, report: nil))
            }
            progress = Progress(done: outcomes.count, total: total)
        }
        return true
    }

    /// Прочитанное для истории: списки за больший срок и серии, которых индекс не читал.
    private struct HistoryInput: Sendable {
        var sdnn: [ReadinessInput.QuantitySample]
        var resting: [ReadinessInput.QuantitySample]
        var sleep: [ReadinessInput.SleepSpan]
        var series: [ReadinessInput.SeriesRef] = []
        var errors: [String] = []
    }

    /// Списки с D−42 и сон с D−14 (`ReadinessHistory`). Если запрос не удался, остаётся то,
    /// что уже прочитано для индекса: график короче или с разрывом, но верный.
    private func readHistory(from historyStart: Date, day: Date, calendar: Calendar, hasSystemSeries: Bool,
                             sdnn: [HealthQuantityReading],
                             resting: [HealthQuantityReading], sleep: [SleepSegment]) async -> HistoryInput {
        let start = ReadinessHistory.readingStart(for: day, calendar: calendar)
        let reader = self.reader
        var input = HistoryInput(sdnn: Self.samples(sdnn), resting: Self.samples(resting), sleep: Self.spans(sleep))
        switch await Self.capture({ try await reader.heartbeatSeries(from: start, to: historyStart) }) {
        case .success(let list):
            input.series = ReadinessHistory.extraSeriesToRead(
                ReadinessInput.preferred(list, systemKnown: hasSystemSeries, origin: \.source.origin)
                    .map { ReadinessInput.SeriesRef(id: $0.id, start: $0.start) }, day: day, calendar: calendar)
        case .failure(let failure): input.errors.append("Серии ударов: \(failure.message)")
        }
        switch await Self.capture({ try await reader.heartRateVariabilitySDNN(from: start, to: day) }) {
        case .success(let list): input.sdnn = Self.samples(list)
        case .failure(let failure): input.errors.append("SDNN: \(failure.message)")
        }
        switch await Self.capture({ try await reader.restingHeartRate(from: start, to: day) }) {
        case .success(let list): input.resting = Self.samples(list)
        case .failure(let failure): input.errors.append("Пульс покоя: \(failure.message)")
        }
        let sleepStart = ReadinessHistory.sleepStart(for: day, calendar: calendar)
        switch await Self.capture({ try await reader.sleepSegments(from: sleepStart, to: day) }) {
        case .success(let list): input.sleep = Self.spans(list)
        case .failure(let failure): input.errors.append("Сон: \(failure.message)")
        }
        return input
    }

    private static func samples(_ readings: [HealthQuantityReading]) -> [ReadinessInput.QuantitySample] {
        ReadinessInput.preferred(readings, origin: \.source.origin)
            .map { ReadinessInput.QuantitySample(date: $0.start, value: $0.value) }
    }

    private static func spans(_ segments: [SleepSegment]) -> [ReadinessInput.SleepSpan] {
        segments.map {
            ReadinessInput.SleepSpan(start: $0.start, end: $0.end, isAsleep: $0.stage.countsAsAsleep, origin: $0.source.origin)
        }
    }

    /// Ряды и зоны прошлых дней, вне главного потока. Счётчики второго сбора не нужны:
    /// экран подробностей рассказывает о входе индекса, а не графика.
    private nonisolated static func history(result: ReadinessResult, series: [ReadinessInput.SeriesOutcome],
                                            extra: HistoryInput, canRebuildPastZones: Bool,
                                            day: Date, calendar: Calendar,
                                            trainingStarts: [Date]) async -> ReadinessHistory {
        let collected = ReadinessInput.collect(seriesFound: series.count, series: series, sdnn: extra.sdnn,
                                               restingHeartRate: extra.resting, sleep: extra.sleep,
                                               day: day, calendar: calendar, trainingStarts: trainingStarts)
        return ReadinessHistory.make(day: day, result: result, hrv: collected.hrv,
                                     restingHeartRate: collected.restingHeartRate,
                                     asleepIntervals: collected.asleepIntervals,
                                     canRebuildPastZones: canRebuildPastZones, calendar: calendar)
    }

    /// Читает удары одной серии и считает по ним RMSSD.
    /// nonisolated: и чтение, и расчёт идут вне главного потока, экран не замирает.
    private nonisolated static func report(reader: HealthDataReader, id: UUID) async throws -> RMSSDReport {
        RMSSDCalculator.analyze(try await reader.heartbeats(inSeriesWith: id))
    }

    /// Сбор входов и расчёт индекса, тоже вне главного потока.
    private nonisolated static func assess(
        seriesFound: Int,
        series: [ReadinessInput.SeriesOutcome],
        sdnn: [ReadinessInput.QuantitySample],
        restingHeartRate: [ReadinessInput.QuantitySample],
        sleep: [ReadinessInput.SleepSpan],
        day: Date,
        calendar: Calendar,
        trainingStarts: [Date]
    ) async -> (ReadinessResult, early: ReadinessResult?, ReadinessInput.Tally, lastHRV: Date?) {
        let collected = ReadinessInput.collect(seriesFound: seriesFound, series: series, sdnn: sdnn,
                                               restingHeartRate: restingHeartRate, sleep: sleep,
                                               day: day, calendar: calendar, trainingStarts: trainingStarts)
        let result = ReadinessCalculator.assess(day: day, hrv: collected.hrv,
                                                restingHeartRate: collected.restingHeartRate,
                                                asleepIntervals: collected.asleepIntervals,
                                                calendar: calendar)
        let early = ReadinessCalculator.earlyEstimate(for: result, hrv: collected.hrv,
                                                      restingHeartRate: collected.restingHeartRate,
                                                      asleepIntervals: collected.asleepIntervals, calendar: calendar)
        let lastHRV = ReadinessInput.lastHRV(collected.hrv, channel: result.hrv.channel, day: day, calendar: calendar)
        return (result, early, collected.tally, lastHRV)
    }

    /// Выполняет чтение и превращает ошибку в HealthReadFailure.
    private static func capture<Value: Sendable>(
        _ body: () async throws -> Value
    ) async -> Result<Value, HealthReadFailure> {
        do {
            return .success(try await body())
        } catch {
            return .failure(HealthReadFailure(error))
        }
    }
}
