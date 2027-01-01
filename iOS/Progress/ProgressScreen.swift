// Вкладка «Прогресс»: рабочий вес по упражнению, прирост, лучший подход, расчётный максимум.
// Отсюда же открываются все тренировки («История»).
// Ничего не считает: точки, прирост и слова готовит Shared/Progress.
// Вид «Панель 2»: docs/design/panel-2.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

/// Куда можно уйти с «Прогресса».
enum ProgressRoute: Hashable {
    case history
    case record(folderName: String)
}

struct ProgressScreen: View {
    @EnvironmentObject private var store: RecordsStore
    @Environment(PlanStore.self) private var plan
    @State private var path: [ProgressRoute] = []
    /// Код упражнения, которое выбрал человек. nil: не выбирал, показано первое.
    @State private var chosenCode: String?
    @State private var selectedDay: Int?
    @State private var anchor: UnitPoint?

    init() {
        #if DEBUG
        if let demo = DemoProgress.current {
            _path = State(initialValue: demo.path)
            _chosenCode = State(initialValue: demo.exercise)
            _selectedDay = State(initialValue: demo.lightDay)
            _anchor = State(initialValue: DemoMode.current?.anchor)
        }
        #endif
    }

    var body: some View {
        let all = ExerciseProgress.all(from: store.records)
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    VStack(alignment: .leading, spacing: 24) {
                        if let first = all.compactMap({ $0.days.first?.number }).min() {
                            Text(verbatim: "С \(DayName.day(Self.date(first)))")
                                .foregroundStyle(Theme.secondaryText)
                        }
                        if let problem = store.problem { ProblemText(problem) }
                        if let current = all.first(where: { $0.code == chosenCode }) ?? all.first {
                            exerciseSwitch(all, current)
                            ExerciseSection(progress: current, equipment: equipment(current), selectedDay: $selectedDay)
                        } else {
                            EmptyCard(hasRecords: !store.records.isEmpty)
                                .padding(.top, 12)
                        }
                    }
                    if !store.records.isEmpty { historyRow }
                }
                // Как у системного заголовка и у «Сегодня».
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                .fitsScreenWidth()
            }
            .defaultScrollAnchor(anchor)
            .background(Theme.background)
            .navigationTitle("Прогресс")
            .refreshable {
                store.problem = nil
                store.reload()
            }
            .navigationDestination(for: ProgressRoute.self) { route in
                switch route {
                case .history: RecordsScreen()
                case .record(let folderName): RecordDetailScreen(folderName: folderName)
                }
            }
        }
        .onChange(of: chosenCode) { selectedDay = nil }
    }

    @ViewBuilder
    private func exerciseSwitch(_ all: [ExerciseProgress], _ current: ExerciseProgress) -> some View {
        // Переключатель из одного варианта выглядел бы сломанной кнопкой.
        if all.count > 1 {
            SegmentSwitch(items: all.map(\.code),
                          selection: Binding { current.code } set: { chosenCode = $0 },
                          title: { RecordText.exerciseName($0, plan.program) })
        } else {
            Text(verbatim: RecordText.exerciseName(current.code, plan.program))
                .font(.title3.weight(.semibold))
        }
    }

    private var historyRow: some View {
        NavigationLink(value: ProgressRoute.history) {
            HStack(spacing: 8) {
                Text("Все тренировки")
                    .font(.body.weight(.medium))
                Spacer(minLength: 8)
                Text(verbatim: String(store.records.count))
                    .foregroundStyle(Theme.secondaryText)
                RowChevron()
            }
            .frame(minHeight: 56)
            .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
            .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Все тренировки, \(store.records.count)"))
        .accessibilityAddTraits(.isButton)
    }

    private func equipment(_ progress: ExerciseProgress) -> Equipment? {
        plan.program?.exercise(code: progress.code)?.equipment
    }

    static func date(_ day: Int) -> Date { ExerciseProgress.date(ofDay: day, in: .current) }
}

/// Одно упражнение: число, график, итоги, последние дни.
private struct ExerciseSection: View {
    let progress: ExerciseProgress
    let equipment: Equipment?
    @Binding var selectedDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            if progress.hasChart, let last = progress.regular.last {
                let day = progress.plotted.first { $0.number == selectedDay } ?? last
                VStack(alignment: .leading, spacing: 20) {
                    DayHeadline(day: day, equipment: equipment)
                    ProgressChart(progress: progress, equipment: equipment, day: day, initialDay: last) {
                        selectedDay = $0
                    }
                }
                totals
                DayList(title: "Последние", days: progress.days, equipment: equipment, namesLight: false)
            } else {
                Card {
                    Text("Пока рано для графика")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: ProgressText.tooEarly(progress))
                        .foregroundStyle(Theme.secondaryText)
                }
                DayList(title: "Сделано", days: progress.days, equipment: equipment, namesLight: true)
            }
        }
    }

    private var totals: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { totalItems }
            // Крупный шрифт: в столбик, чтобы числа не переносились.
            VStack(alignment: .leading, spacing: 16) { totalItems }
        }
    }

    @ViewBuilder
    private var totalItems: some View {
        if let gain = progress.gain {
            Total(title: "Прирост", value: ProgressText.gain(gain, progress.measure))
        }
        if let best = progress.best {
            Total(title: "Лучший", value: ProgressText.short(best, equipment), spoken: ProgressText.spoken(best, equipment))
        }
        // Нет числа, нет и плитки: у своего веса и у долгих подходов максимум не считается.
        if let estimate = progress.estimatedMax(equipment: equipment) {
            Total(title: "≈ Максимум", value: ProgressText.estimatedMax(estimate),
                  spoken: "примерно \(PlanText.spokenKilograms(estimate.rounded()))", spokenTitle: "Расчётный максимум")
        }
    }
}

private struct Total: View {
    let title: String
    let value: String
    var spoken: String?
    var spokenTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Text(verbatim: value)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(spokenTitle ?? title): \(spoken ?? value)"))
    }
}

/// Крупно вес и повторения выбранного дня.
private struct DayHeadline: View {
    let day: ExerciseProgress.Day
    let equipment: Equipment?
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let headline = ProgressText.headline(day, equipment)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: headline.value)
                    .font(.system(size: min(size, 84), weight: .semibold))
                    .contentTransition(reduceMotion ? .identity : .numericText())
                Text(verbatim: headline.unit)
                    .font(.title3)
                    .foregroundStyle(Theme.secondaryText)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Text(verbatim: note)
                .foregroundStyle(Theme.secondaryText)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: day)
        // То же самое произносит график, у него же и выбор дня.
        .accessibilityHidden(true)
    }

    private var note: String {
        [DayName.day(ProgressScreen.date(day.number)), ProgressText.note(day)].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Последние дни упражнения, новые сверху.
private struct DayList: View {
    let title: String
    let days: [ExerciseProgress.Day]
    let equipment: Equipment?
    let namesLight: Bool
    private static let limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: title)
            VStack(spacing: 0) {
                ForEach(days.suffix(Self.limit).reversed(), id: \.number) { row($0) }
            }
        }
    }

    private func row(_ day: ExerciseProgress.Day) -> some View {
        let date = ProgressScreen.date(day.number)
        return AdaptiveRow {
            HStack(spacing: 16) {
                Text(verbatim: DayName.short(date))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(minWidth: 62, alignment: .leading)
                Text(verbatim: ProgressText.short(day, equipment))
                    .fontWeight(.medium)
            }
            .lineLimit(1)
        } trailing: {
            HStack(spacing: 8) {
                Text(verbatim: ProgressText.rowNote(day, namesLight: namesLight))
                    .foregroundStyle(Theme.secondaryText)
                // Кружок тот же, что на графике.
                if day.kind == .light { LightMark() }
            }
            .font(.subheadline)
        }
        .monospacedDigit()
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [DayName.day(date), ProgressText.spoken(day, equipment), ProgressText.note(day)]
            .filter { !$0.isEmpty }.joined(separator: ", ")))
    }
}

/// Нет ни одного годного подхода.
private struct EmptyCard: View {
    let hasRecords: Bool

    var body: some View {
        Card {
            Text(hasRecords ? "Подходов с весом пока нет" : "Тренировок пока нет")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(hasRecords
                ? "Рабочий вес появится, когда в записях будут подходы с весом и повторениями."
                : "Подходы записывают часы. После тренировки откройте приложение на часах: запись придёт сюда сама, большой файл может идти несколько минут.")
                .foregroundStyle(Theme.secondaryText)
        }
    }
}
