// Экран итога: сколько сделано и ушла ли запись на iPhone. Технические числа записи
// на отдельном экране «Подробности».
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct SummaryScreen: View {
    @ObservedObject var controller: WorkoutController
    @ObservedObject var sender: SessionSender

    /// Итога нет, а запись уже закрыта: не записался meta.json.
    private var isIncomplete: Bool {
        controller.summary.map { $0.writeFailure != nil } ?? (controller.errorText != nil)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if controller.summary == nil, controller.errorText == nil {
                    // Итог приходит с очереди записи на мгновение позже снимка.
                    ProgressView()
                } else {
                    StateHeader(systemImage: isIncomplete ? "questionmark" : "checkmark.circle",
                                color: isIncomplete ? WatchTheme.warning : WatchTheme.good,
                                title: isIncomplete ? "Записано не всё" : "Записано")
                        .besideClock()
                }
                if isIncomplete, let failure = controller.summary?.writeFailure ?? controller.errorText {
                    Text(verbatim: failure)
                        .font(.system(size: 13))
                        .foregroundStyle(WatchTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let summary = controller.summary {
                    // Передача идёт в фоне и для часа записи может занять
                    // минуты: экран честно показывает, что ещё не ушло.
                    transfer(summary)
                    numbers(summary)
                        .padding(.top, 6)
                    NavigationLink("Подробности") { RecordingDetails(summary: summary) }
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                        .padding(.top, 2)
                    // Запись закрыта, а ошибка от HealthKit: тренировка не попала в «Здоровье».
                    if let error = controller.errorText {
                        MessageLine(text: error, isError: true)
                    }
                }
            }
            .padding(.horizontal, WatchTheme.textInset)
            .padding(.bottom, 6)
        }
        .topGlow(controller.summary == nil && !isIncomplete ? nil : isIncomplete ? WatchTheme.warning : WatchTheme.good)
        .pinnedButton {
            Button("Готово") { controller.resetForNewWorkout() }
        }
    }

    private func transfer(_ summary: WatchFlow.SessionSummary) -> some View {
        VStack(spacing: 5) {
            let lines = sender.statusLines(forFolder: summary.folderName)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line)
                    .font(.system(size: 13))
                    .foregroundStyle(WatchTheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if index == 0, let share = sender.sentShare(forFolder: summary.folderName) {
                    // Своя полоска: системная втрое толще и спорит с кнопкой.
                    Capsule()
                        .fill(WatchTheme.quietFill)
                        .overlay(alignment: .leading) {
                            GeometryReader { proxy in
                                Capsule().fill(WatchTheme.accent).frame(width: proxy.size.width * share)
                            }
                        }
                        .frame(height: 4)
                        // Доля файлов уже названа строкой выше.
                        .accessibilityHidden(true)
                }
            }
        }
    }

    private func numbers(_ summary: WatchFlow.SessionSummary) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .top) {
                if let progress = controller.guide.progress {
                    SummaryNumber(value: "\(progress.done)", caption: "из \(progress.total) по плану")
                } else {
                    SummaryNumber(value: "\(summary.setCount)",
                                  caption: PlanText.plural(summary.setCount, "подход", "подхода", "подходов"))
                }
                SummaryNumber(value: Recording.durationText(summary.durationS), caption: "длительность")
            }
            // Разминка и подходы сверх плана: в план не вошли, но записаны.
            if let progress = controller.guide.progress, progress.done != summary.setCount {
                Text(verbatim: "Всего подходов: \(summary.setCount)")
                    .font(.system(size: 12))
                    .foregroundStyle(WatchTheme.secondaryText)
            }
        }
    }
}

private struct SummaryNumber: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: value)
                .font(.number(26))
            Text(verbatim: caption)
                .font(.caption2)
                .foregroundStyle(WatchTheme.secondaryText)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Числа для исследования и поиска ошибок, а не для зала.
private struct RecordingDetails: View {
    let summary: WatchFlow.SessionSummary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                // Настоящая частота датчика: запрошено 100 Гц, сколько
                // вышло на деле, видно только здесь и в meta.json.
                if let rate = summary.meanMotionRateHz {
                    Text(verbatim: "Частота замеров: \(Recording.formatFixed(rate, decimals: 1).replacingOccurrences(of: ".", with: ",")) Гц")
                } else {
                    Text("Замеров движения нет")
                }
                Text(verbatim: "Размер: \(ByteCountFormatter.string(fromByteCount: Int64(summary.totalBytes), countStyle: .file))")
                Text(verbatim: "Папка: \(summary.folderName)")
                    .foregroundStyle(WatchTheme.secondaryText)
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
        .navigationTitle("Подробности")
    }
}
