// Экран одной серии межударных интервалов: сведения о серии, сводка разбора
// и все удары по одному. Удары читаются при открытии экрана, поэтому
// разобрать можно и серию, которая не вошла в 20 новейших.
// Строки строятся теми же помощниками, что и отчёт (HealthCheckFormat).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct HeartbeatSeriesDetailView: View {
    let series: HeartbeatSeriesInfo
    let reader: HealthDataReader
    let calendar: Calendar

    /// nil: ещё читается.
    @State private var beats: Result<[Heartbeat], HealthReadFailure>?

    var body: some View {
        List {
            Group {
                seriesSection
                switch beats {
                case nil:
                    Section("Разбор") {
                        ProgressView()
                    }
                case .failure(let failure)?:
                    Section("Разбор") {
                        ProblemText(HealthCheckFormat.readError(failure))
                    }
                case .success(let list)?:
                    analysisSections(list)
                }
            }
            .themedRows()
        }
        .themedList()
        .navigationTitle("Серия ударов")
        .task { await loadBeats() }
    }

    private var seriesSection: some View {
        Section("Серия") {
            LabeledContent("Начало", value: HealthCheckFormat.dateTimeSeconds(series.start, calendar: calendar))
            LabeledContent("Конец", value: HealthCheckFormat.dateTimeSeconds(series.end, calendar: calendar))
            LabeledContent("Длительность", value: HealthCheckFormat.seconds(series.end.timeIntervalSince(series.start)))
            LabeledContent("Ударов по HealthKit", value: "\(series.reportedBeatCount)")
            VStack(alignment: .leading, spacing: 2) {
                Text("Источник")
                Text(verbatim: series.source.fullDescription)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    @ViewBuilder
    private func analysisSections(_ list: [Heartbeat]) -> some View {
        let summary = BeatIntervalSummary(beats: list)
        let steps = BeatIntervalSummary.steps(list)
        Section("Разбор") {
            LabeledContent("Прочитано ударов", value: "\(summary.beatCount)")
            if summary.beatCount != series.reportedBeatCount {
                ProblemText("Число ударов не совпадает с HealthKit: прочитано \(summary.beatCount), "
                    + "по HealthKit \(series.reportedBeatCount)")
            }
            LabeledContent("Пропусков", value: "\(summary.gapCount)")
            if let first = summary.firstBeatTime, let last = summary.lastBeatTime {
                LabeledContent("Первый удар", value: "\(HealthCheckFormat.decimal(first, digits: 3)) с от начала")
                LabeledContent("Последний удар", value: "\(HealthCheckFormat.decimal(last, digits: 3)) с от начала")
            }
            LabeledContent("Интервалов без пропуска", value: "\(summary.intervalCount)")
            if let low = summary.minIntervalMs, let mid = summary.medianIntervalMs, let high = summary.maxIntervalMs {
                LabeledContent(
                    "Мин / медиана / макс",
                    value: "\(HealthCheckFormat.decimal(low, digits: 0)) / "
                        + "\(HealthCheckFormat.decimal(mid, digits: 0)) / "
                        + "\(HealthCheckFormat.decimal(high, digits: 0)) мс")
            }
            if summary.nonIncreasingCount > 0 {
                LabeledContent("Время не растёт", value: "\(summary.nonIncreasingCount)")
            }
        }
        Section("Удары") {
            // steps.count == list.count по построению BeatIntervalSummary.steps.
            ForEach(list.indices, id: \.self) { i in
                Text(verbatim: HealthCheckFormat.beatLine(number: i + 1, beat: list[i], step: steps[i]))
                    .font(.callout.monospacedDigit())
            }
        }
    }

    private func loadBeats() async {
        // .task срабатывает при каждом появлении экрана, читаем один раз.
        guard beats == nil else { return }
        do {
            beats = .success(try await reader.heartbeats(inSeriesWith: series.id))
        } catch {
            // Ушли с экрана до конца чтения: ошибку не запоминаем,
            // при следующем открытии прочитаем заново. Неполный список сюда
            // тоже приходит ошибкой: reader проверяет отмену после цикла.
            guard !Task.isCancelled else { return }
            beats = .failure(HealthReadFailure(error))
        }
    }
}
