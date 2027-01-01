// «Все тренировки»: записи, переданные с часов, с пометкой о полноте, и освобождение места.
// Открывается с «Прогресса» и живёт в его NavigationStack.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct RecordsScreen: View {
    @EnvironmentObject private var store: RecordsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let problem = store.problem { ProblemText(problem) }
                if store.records.isEmpty {
                    ContentUnavailableView(
                        "Тренировок пока нет",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Здесь появятся тренировки с часов. После тренировки откройте приложение на часах: файлы идут в фоне, большой файл может идти несколько минут."))
                } else {
                    StorageRow(records: store.records)
                    // Ленивый столбик: записей за год больше сотни.
                    LazyVStack(spacing: 0) {
                        ForEach(store.records, id: \.folderName) { record in
                            NavigationLink(value: ProgressRoute.record(folderName: record.folderName)) {
                                RecordRow(record: record)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .fitsScreenWidth()
        }
        .background(Theme.background)
        .navigationTitle("История")
        .refreshable {
            store.problem = nil
            store.reload()
        }
    }
}

/// Сколько места занимают записи и кнопка, которая удаляет движение старых тренировок.
/// Стоит над списком: под сотней записей её никто бы не нашёл.
private struct StorageRow: View {
    let records: [Recording.SessionOverview]
    @EnvironmentObject private var store: RecordsStore
    @State private var isConfirming = false

    var body: some View {
        let removable = Recording.removableMotion(in: records)
        let size = RecordText.bytes(removable.reduce(0) { $0 + $1.bytes })
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Занято \(RecordText.bytes(records.reduce(0) { $0 + $1.totalBytes }))")
                    .font(.body.weight(.medium))
                Text(verbatim: removable.isEmpty ? "Движение трёх последних тренировок не удаляется"
                    : "Движение старых тренировок: \(size)")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        } trailing: {
            if !removable.isEmpty {
                Button("Освободить") { isConfirming = true }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Освободить место")
            }
        }
        .confirmationDialog("Удалить файлы движения?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Удалить \(size)", role: .destructive) {
                store.removeMotion(from: Set(removable.map(\.folderName)))
            }
        } message: {
            Text(verbatim: "\(ProgressText.trainings(removable.count)), \(size). Подходы, пульс и графики останутся, а движение восстановить нельзя. Оно нужно для исследования: сначала отправьте записи на Mac.")
        }
        #if DEBUG
        .onAppear { isConfirming = DemoProgress.current?.isConfirming ?? false }
        #endif
    }
}

/// Упражнения, дата, объём и пометка о неполноте.
private struct RecordSummary: View {
    let record: Recording.SessionOverview
    @Environment(PlanStore.self) private var plan

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: RecordText.exercises(record, plan.program))
                .font(.headline)
            Text(verbatim: RecordText.start(record))
            Text(verbatim: RecordText.volume(record))
                .foregroundStyle(Theme.secondaryText)
            if let warning = RecordText.warning(record) {
                ProblemText(warning)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// Строка «Истории»: прямо на фоне, с разделителем.
private struct RecordRow: View {
    let record: Recording.SessionOverview

    var body: some View {
        HStack(spacing: 8) {
            RecordSummary(record: record)
            Spacer(minLength: 0)
            RowChevron()
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Карточка последней записи для «Сегодня».
struct RecordCard: View {
    let record: Recording.SessionOverview

    var body: some View {
        Card {
            HStack(spacing: 8) {
                RecordSummary(record: record)
                Spacer(minLength: 0)
                RowChevron()
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Тексты записи для списка и экрана записи. Чего в записи нет, показывается
/// прочерком: meta.json мог ещё не прийти.
enum RecordText {
    static let dash = "--"

    /// Дата и время начала в часовом поясе часов из meta.json.
    static func start(_ record: Recording.SessionOverview) -> String {
        guard let date = record.startDate else { return record.folderName }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.timeZone = record.timeZoneIdentifier.flatMap { TimeZone(identifier: $0) } ?? .current
        return formatter.string(from: date)
    }

    static func duration(_ record: Recording.SessionOverview) -> String {
        record.durationS.map { Recording.durationText($0) } ?? dash
    }

    /// «5 подходов, 42:10»; чего нет, того в строке нет.
    static func volume(_ record: Recording.SessionOverview) -> String {
        var parts = [record.sets.map { PlanText.sets($0.count) } ?? "подходы ещё не пришли"]
        if let duration = record.durationS { parts.append(Recording.durationText(duration)) }
        return parts.joined(separator: ", ")
    }

    /// Пометка для списка простыми словами; имена файлов остаются в технических подробностях.
    static func warning(_ record: Recording.SessionOverview) -> String? {
        switch record.state {
        case .complete: nil
        case .incomplete: "Неполная запись: пришли не все файлы"
        case .waitingForMeta: "Неполная запись: описание ещё не пришло"
        case .unreadableMeta: "Описание записи не читается"
        }
    }

    static func setCount(_ record: Recording.SessionOverview) -> String {
        record.sets.map { String($0.count) } ?? dash
    }

    static func exercises(_ record: Recording.SessionOverview, _ program: TrainingProgram?) -> String {
        guard !record.exercises.isEmpty else { return "Упражнения неизвестны" }
        return record.exercises.map { exerciseName($0, program) }.joined(separator: ", ")
    }

    /// Название упражнения по коду из файла. В записи только код, а название своего упражнения
    /// знает справочник программы, в том числе убранного.
    static func exerciseName(_ code: String, _ program: TrainingProgram?) -> String {
        program?.exerciseName(code: code) ?? TrainingProgram.unknownExerciseName(code: code)
    }

    static func weight(_ kilograms: Double, of code: String, _ program: TrainingProgram?) -> WeightDisplay {
        WeightDisplay(kilograms, program?.exercise(code: code)?.equipment)
    }

    static func rate(_ record: Recording.SessionOverview) -> String {
        guard let rate = record.meanMotionRateHz else { return dash }
        return decimal(rate, digits: 1) + " Гц"
    }

    static func battery(_ record: Recording.SessionOverview) -> String {
        "\(percent(record.batteryStart)) → \(percent(record.batteryEnd))"
    }

    private static func percent(_ level: Double?) -> String {
        guard let level else { return dash }
        return "\(Int((level * 100).rounded())) %"
    }

    static func status(_ record: Recording.SessionOverview) -> String {
        switch record.state {
        case .complete:
            guard let bytes = record.removedMotionBytes else { return "Полный" }
            return "Полный, движение (\(self.bytes(bytes))) удалено с iPhone"
        case .incomplete:
            return record.completeness?.summaryText ?? "Неполный"
        case .waitingForMeta:
            return "Ждём meta.json, получено файлов: \(record.files.count)"
        case .unreadableMeta:
            return "meta.json не читается"
        }
    }

    static func bytes(_ count: Int) -> String {
        // Язык задан явно, как у дат: в телефоне может стоять другой.
        Int64(count).formatted(.byteCount(style: .file).locale(Locale(identifier: "ru_RU")))
    }

    /// Число с запятой: «99,8», «102,5».
    static func decimal(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Строка подхода: «1. Присед, 100 кг, повторений 5 (насчитано 5), запас 1-2, 0:30».
    static func set(_ row: Recording.SetRow, _ program: TrainingProgram?) -> String {
        var parts = ["\(row.setNumber). \(exerciseName(row.exercise, program))"]
        parts.append(row.weightKg.map { weight($0, of: row.exercise, program).text } ?? "вес \(dash)")
        let actual = row.repsActual.map { String($0) } ?? dash
        let counted = row.repsCounted.map { String($0) } ?? dash
        parts.append("повторений \(actual) (насчитано \(counted))")
        parts.append("запас \(row.rir?.rawValue ?? dash)")
        parts.append(Recording.durationText(row.tEnd - row.tStart))
        return parts.joined(separator: ", ")
    }
}
