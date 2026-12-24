// Экран проверки данных HealthKit. Открывается из «Профиля», своего NavigationStack нет.
// По кнопке «Проверить данные» запрашивает разрешение на чтение и показывает
// за последние 7 суток серии межударных интервалов, SDNN, пульс покоя и сон,
// у каждого образца источник (имя, productType, версия ОС). Зачем: проверить,
// пишут ли Apple Watch SE 1-го поколения межударные интервалы
// (docs/research/apple-platform.md, раздел 5; docs/defense/health-check-screen.md).
// Кнопка «Поделиться отчётом» отдаёт то же самое текстом.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct HealthScreen: View {
    @State private var model: HealthCheckModel

    /// Модель создаётся здесь по умолчанию; демонстрационный режим передаёт свою.
    init(model: HealthCheckModel = HealthCheckModel()) {
        _model = State(initialValue: model)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Здоровье")
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        if !model.isHealthDataAvailable {
            ContentUnavailableView(
                "«Здоровье» недоступно",
                systemImage: "heart.slash",
                description: Text("На этом устройстве нет HealthKit."))
        } else if let snapshot = model.snapshot {
            HealthCheckList(model: model, snapshot: snapshot)
        } else {
            startView
        }
    }

    /// Первый вход: окно разрешения появляется только по кнопке,
    /// чтобы пользователь понимал, откуда оно взялось.
    private var startView: some View {
        ContentUnavailableView {
            Label("Проверка данных", systemImage: "heart.text.square")
        } description: {
            Text("Экран покажет, что лежит в «Здоровье» за последние 7 суток: серии межударных интервалов, вариабельность SDNN, пульс покоя и сон, и с какого устройства пришёл каждый образец.")
            if let error = model.authorizationError {
                ProblemText(error)
            }
        } actions: {
            if model.isLoading {
                ProgressView()
            } else {
                Button("Проверить данные") {
                    Task { await model.load() }
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

/// Список разделов, когда данные уже прочитаны. Остаётся на экране и во время
/// обновления: старый срез виден, пока не придёт новый.
private struct HealthCheckList: View {
    let model: HealthCheckModel
    let snapshot: HealthCheckSnapshot

    private var calendar: Calendar { model.calendar }

    var body: some View {
        List {
            Group {
                headerSection
                seriesSection
                variabilitySection
                restingSection
                sleepSection
            }
            .themedRows()
        }
        .themedList()
        .refreshable { await model.load() }
        .toolbar {
            // Справа, а не слева: слева теперь кнопка «Назад».
            ToolbarItem(placement: .topBarTrailing) {
                if model.isLoading {
                    ProgressView()
                } else {
                    Button("Обновить") {
                        Task { await model.load() }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: model.reportText, subject: Text("Проверка данных «Здоровья»")) {
                    Label("Поделиться отчётом", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    private var headerSection: some View {
        Section("Период") {
            Text(verbatim: HealthCheckFormat.period(from: snapshot.periodStart, to: snapshot.periodEnd,
                                                    calendar: calendar))
            Text("Пустой раздел значит: нет данных или нет доступа. Данные с часов появляются на iPhone после синхронизации.")
                .font(.footnote)
            // Пользователь меняет разрешения в «Настройках» или в «Здоровье»
            // (документация requestAuthorization).
            Text("Разрешения меняются в «Настройках» или в приложении «Здоровье».")
                .font(.footnote)
            if let error = model.authorizationError {
                ProblemText(error)
            }
        }
    }

    private var seriesSection: some View {
        ResultSection(title: "Межударные интервалы", result: snapshot.heartbeatSeries) { list in
            SourceCountsView(totalLabel: "Всего за период", sources: list.map { $0.source })
            ForEach(list) { info in
                NavigationLink {
                    HeartbeatSeriesDetailView(series: info, reader: model.reader, calendar: calendar)
                } label: {
                    SeriesRow(info: info, summary: snapshot.beatSummaries[info.id], calendar: calendar)
                }
            }
        }
    }

    private var variabilitySection: some View {
        ResultSection(title: "Вариабельность (SDNN)", result: snapshot.heartRateVariability) { list in
            let shown = Array(list.prefix(HealthCheckLimits.recentSDNN))
            SourceCountsView(totalLabel: "Всего за период", sources: list.map { $0.source })
            Text(verbatim: "Последние \(shown.count):")
                .foregroundStyle(Theme.secondaryText)
            ForEach(shown.indices, id: \.self) { i in
                ReadingRow(
                    text: "\(HealthCheckFormat.dayTime(shown[i].start, calendar: calendar)); "
                        + "\(HealthCheckFormat.decimal(shown[i].value, digits: 1)) мс",
                    source: shown[i].source)
            }
        }
    }

    private var restingSection: some View {
        ResultSection(title: "Пульс покоя", result: snapshot.restingHeartRate) { list in
            SourceCountsView(totalLabel: "Всего за период", sources: list.map { $0.source })
            ForEach(list.indices, id: \.self) { i in
                ReadingRow(
                    text: "\(HealthCheckFormat.dayTime(list[i].start, calendar: calendar)); "
                        + "\(HealthCheckFormat.decimal(list[i].value, digits: 0)) уд/мин",
                    source: list[i].source)
            }
        }
    }

    private var sleepSection: some View {
        ResultSection(title: "Сон", result: snapshot.sleep) { list in
            SourceCountsView(totalLabel: "Интервалов за период", sources: list.map { $0.source })
            ForEach(SleepNightSummary.group(list, calendar: calendar), id: \.night) { night in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: HealthCheckFormat.nightTitle(night, calendar: calendar))
                        .font(.subheadline.weight(.semibold))
                    ForEach(night.sources, id: \.source) { totals in
                        Text(verbatim: totals.source.shortLabel)
                            .font(.footnote)
                        ForEach(totals.stages, id: \.stage) { total in
                            Text(verbatim: HealthCheckFormat.stageTotal(total))
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
            Text(verbatim: HealthCheckReport.overlapNote)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Раздел с тремя состояниями: ошибка чтения, пусто, данные.
/// Тексты пустого раздела и ошибки те же, что в отчёте.
private struct ResultSection<Item, Content: View>: View {
    let title: String
    let result: Result<[Item], HealthReadFailure>
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        Section {
            switch result {
            case .failure(let failure):
                ProblemText(HealthCheckFormat.readError(failure))
            case .success(let items):
                if items.isEmpty {
                    Text(verbatim: HealthCheckReport.emptySection)
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    content(items)
                }
            }
        } header: {
            Text(verbatim: title)
        }
    }
}

/// «Всего за период» и число образцов по источникам. Под короткой подписью
/// полное описание источника: по нему отличают часы от iPhone и чужих приложений.
private struct SourceCountsView: View {
    let totalLabel: String
    let sources: [HealthSource]

    var body: some View {
        Text(verbatim: "\(totalLabel): \(sources.count)")
        ForEach(HealthSourceCount.counts(of: sources)) { entry in
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(entry.source.shortLabel): \(entry.count)")
                Text(verbatim: entry.source.fullDescription)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

/// Строка серии: начало, длительность, число ударов по HealthKit,
/// сводка разбора (если удары читались) и источник.
private struct SeriesRow: View {
    let info: HeartbeatSeriesInfo
    let summary: Result<BeatIntervalSummary, HealthReadFailure>?
    let calendar: Calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(HealthCheckFormat.dayTime(info.start, calendar: calendar)), "
                 + "\(HealthCheckFormat.seconds(info.end.timeIntervalSince(info.start))), "
                 + "ударов \(info.reportedBeatCount) по HealthKit")
            switch summary {
            case .success(let value)?:
                Text(verbatim: HealthCheckFormat.beatSummary(value, reportedBeatCount: info.reportedBeatCount))
                    .font(.caption)
            case .failure(let failure)?:
                ProblemText("Удары не прочитаны: \(failure.message)")
            case nil:
                EmptyView()
            }
            Text(verbatim: info.source.shortLabel)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}

/// Строка числового значения: время и значение, под ними источник.
private struct ReadingRow: View {
    let text: String
    let source: HealthSource

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: text)
            Text(verbatim: source.shortLabel)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
    }
}
