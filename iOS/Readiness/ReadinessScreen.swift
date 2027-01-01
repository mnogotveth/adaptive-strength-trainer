// Подробности готовности: из чего сложился предварительный утренний индекс.
// Открывается касанием карточки готовности на «Сегодня», своего NavigationStack нет.
// Экран ничего не считает: индекс даёт ReadinessCalculator, все числа и тексты,
// кроме заголовков разделов и кнопок, берутся из функций Shared
// (ReadinessInput, ReadinessStatus.title, ReadinessReason.text).
// Цвет зоны продублирован словами.
// Объяснение: docs/defense/readiness-screen.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ReadinessScreen: View {
    @Environment(ReadinessModel.self) private var model

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Готовность")
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        if !model.isHealthDataAvailable {
            ContentUnavailableView(
                "«Здоровье» недоступно",
                systemImage: "heart.slash",
                description: Text("На этом устройстве нет HealthKit."))
        } else if let outcome = model.outcome {
            ReadinessList(model: model, outcome: outcome)
        } else {
            startView
        }
    }

    /// Первый вход: окно разрешения появляется только по кнопке, как на
    /// экране «Здоровье».
    private var startView: some View {
        ContentUnavailableView {
            Label("Индекс готовности", systemImage: "speedometer")
        } description: {
            Text("Экран прочитает из «Здоровья» вариабельность пульса, пульс покоя и сон за последние недели и покажет предварительную оценку готовности к тренировке.")
            if let error = model.authorizationError {
                ProblemText(error)
            }
        } actions: {
            if model.isLoading {
                ReadinessProgressLine(progress: model.progress)
            } else {
                Button("Рассчитать готовность") {
                    Task { await model.load() }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

/// Ход загрузки: пока число серий неизвестно, общий текст, потом счётчик.
struct ReadinessProgressLine: View {
    let progress: ReadinessModel.Progress?

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            if let progress {
                Text("Читаю серии ударов: \(progress.done) из \(progress.total)")
            } else {
                Text("Читаю данные «Здоровья»")
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
    }
}

/// Разделы итога. Остаётся на экране и во время обновления: прежний итог
/// виден, пока не придёт новый.
private struct ReadinessList: View {
    let model: ReadinessModel
    let outcome: ReadinessOutcome

    private var result: ReadinessResult { outcome.result }
    /// На экране два расчёта. Тогда разделы обычного названы явно: пульс в предварительном
    /// уже может учитываться, а в обычном ещё нет, и без названий строки спорили бы.
    private var hasEarly: Bool { outcome.early != nil }

    var body: some View {
        List {
            Group {
                // Зона, которую человек только что видел на «Сегодня», идёт первой.
                if let early = outcome.early { earlySection(early) }
                indexSection
                reasonsSection
                variabilitySection
                dataSection
                preliminarySection
                footerSection
            }
            .themedRows()
        }
        .themedList()
        // Отдельная задача: перерисовка может отменить задачу жеста посреди загрузки.
        .refreshable { await Task { await model.load() }.value }
    }

    private var indexSection: some View {
        Section(hasEarly ? "Обычный индекс" : "Индекс") {
            VStack(alignment: .leading, spacing: 8) {
                ZoneScale(zone: zone)
                Text(verbatim: result.status.title)
                    .font(.title3.weight(.semibold))
                Text(verbatim: ReadinessInput.loadText(multiplier: result.loadMultiplier))
                // Рядом с разделом «Предварительная оценка» похожая строка путала бы.
                if !hasEarly {
                    Text("Предварительный индекс")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.vertical, 4)
            // Экран мог остаться открытым с вечера: такой итог на веса уже не влияет.
            if model.today(at: Date()) == .notCalculated {
                ProblemText("Итог не за сегодня. Веса идут без поправки, пока не обновите.")
            }
            if let error = model.refreshError ?? model.authorizationError {
                ProblemText(error)
            }
        }
    }

    /// Пока норма набирается: зона по коротким окнам и числа, из которых она вышла.
    private func earlySection(_ early: ReadinessResult) -> some View {
        Section("Предварительная оценка") {
            if case .zone(let zone) = early.status {
                VStack(alignment: .leading, spacing: 8) {
                    ZoneScale(zone: zone)
                    Text(verbatim: zone.dayWord)
                        .font(.title3.weight(.semibold))
                    Text(verbatim: EarlyReadinessText.weights)
                }
                .padding(.vertical, 4)
            }
            reasonRows(early)
            lines(ReadinessInput.hrvLines(early.hrv, window: ReadinessParameters.early.hrvWindow))
            Text(verbatim: EarlyReadinessText.explanation())
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var reasonsSection: some View {
        Section(hasEarly ? "Почему обычного индекса нет" : "Из чего сложился") { reasonRows(result) }
    }

    /// Причины одного расчёта, обычного или предварительного.
    private func reasonRows(_ result: ReadinessResult) -> some View {
        // Номер строки как идентификатор: причин 3 или 4, порядок задан расчётом.
        ForEach(Array(result.reasons.enumerated()), id: \.offset) { _, reason in
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: reason.text)
                if lowersZone(reason, in: result) {
                    Text("понизил зону на ступень")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }

    private var variabilitySection: some View {
        Section(hasEarly ? "Вариабельность для обычного индекса" : "Вариабельность") {
            Text(verbatim: ReadinessInput.channelTitle(result.hrv.channel))
            lines(ReadinessInput.hrvLines(result.hrv, window: ReadinessParameters.standard.hrvWindow))
        }
    }

    private var dataSection: some View {
        Section("Данные за период") {
            lines(ReadinessInput.tallyLines(outcome.tally))
            ForEach(Array(outcome.readErrors.enumerated()), id: \.offset) { _, text in
                ProblemText(text)
            }
            lines(ReadinessInput.missingLines(outcome.tally))
        }
    }

    private var preliminarySection: some View {
        Section(hasEarly ? "Об обычном индексе" : "Почему предварительный") {
            lines(ReadinessInput.preliminaryNotes(result))
        }
    }

    private var footerSection: some View {
        Section {
            Text(verbatim: ReadinessFreshness.text(startedAt: outcome.startedAt, lastHRV: outcome.lastHRV,
                                                   now: Date(), calendar: ReadinessModel.calendarNow()))
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
            if model.isLoading {
                ReadinessProgressLine(progress: model.progress)
            } else {
                Button("Обновить") {
                    Task { await model.load() }
                }
            }
        }
    }

    /// Строки текста одним столбцом; номер строки как идентификатор, потому
    /// что одинаковые строки возможны (две одинаковые ошибки чтения).
    private func lines(_ texts: [String]) -> some View {
        ForEach(Array(texts.enumerated()), id: \.offset) { _, text in
            Text(verbatim: text)
                .font(.footnote)
        }
    }

    private var zone: ReadinessZone? {
        if case .zone(let zone) = result.status { zone } else { nil }
    }

    /// Подпись под причиной пульса или сна, если этот показатель опустил зону.
    /// Сами флаги ставит расчёт; здесь только выбор, под какой строкой писать.
    private func lowersZone(_ reason: ReadinessReason, in result: ReadinessResult) -> Bool {
        switch reason {
        case .restingHRNotEnoughData, .restingHRNormal, .restingHRElevated:
            return result.restingHeartRate.lowersZone
        case .sleepNoData, .sleepEnough, .sleepShort, .sleepDeprived, .sleepDeprivedTwoNights:
            return result.sleep.lowersZone
        case .hrvNoData, .hrvCalibrating, .hrvTooFewRecent, .hrvFlatNorm, .hrvWithinNorm,
             .hrvAboveNorm, .hrvBelowNorm, .hrvFarBelowNorm, .hrvFallbackSDNN:
            return false
        }
    }
}
