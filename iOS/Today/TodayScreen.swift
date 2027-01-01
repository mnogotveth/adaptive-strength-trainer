// Вкладка «Сегодня»: неделя, готовность, график показателя, тренировка с весами на сегодня,
// последняя запись. Части экрана лежат рядом: WeekStrip, ReadinessPanel, MetricChart,
// PlanUpdateSection, WorkoutSection.
// Ничего не считает: готовность и задание приходят из RootTabView, оттуда же задание уходит на часы.
// Вид «Панель 2»: docs/design/panel-2.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct TodayScreen: View {
    let readiness: TodayReadiness
    let assignment: DayAssignment?
    let now: Date
    /// Перед ручным расчётом «сейчас» обновляется: приложение могло быть открыто с вечера.
    let refreshNow: () -> Void
    @Environment(ReadinessModel.self) private var model
    @EnvironmentObject private var records: RecordsStore

    @State private var metric = ReadinessMetric.variability
    /// День, который выбрал человек. nil: не выбирал, график сам берёт последний день со значением.
    @State private var selectedDay: Int?
    @State private var anchor: UnitPoint?

    init(readiness: TodayReadiness, assignment: DayAssignment?, now: Date, refreshNow: @escaping () -> Void) {
        self.readiness = readiness
        self.assignment = assignment
        self.now = now
        self.refreshNow = refreshNow
        #if DEBUG
        if let demo = DemoMode.current {
            _metric = State(initialValue: demo.metric)
            _selectedDay = State(initialValue: demo.chartDay)
            _anchor = State(initialValue: demo.anchor)
        }
        #endif
    }

    private var panel: TodayPanel {
        TodayPanel.resolve(isHealthAvailable: model.isHealthDataAvailable, isLoading: model.isLoading,
                           accessError: model.authorizationError, readErrors: model.outcome?.readErrors ?? [],
                           readiness: readiness, result: model.outcome?.result, early: model.outcome?.early)
    }

    /// История только от сегодняшнего итога: у вчерашнего номера дней сдвинуты на день.
    private var history: ReadinessHistory? {
        readiness == .notCalculated ? nil : model.outcome?.history
    }

    var body: some View {
        let panel = panel
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    VStack(alignment: .leading, spacing: 24) {
                        Text(verbatim: DayName.full(now))
                            .foregroundStyle(Theme.secondaryText)
                        PlanProblemCard()
                        WeekStrip(now: now, zones: history?.zones ?? [:], trainingDays: trainingDays,
                                  selectedDay: $selectedDay)
                            // Под полоской уже есть строка выбранного дня, полный отступ был бы велик.
                            .padding(.bottom, -14)
                    }
                    ReadinessPanel(panel: panel, assignment: assignment, now: now) {
                        refreshNow()
                        Task { await model.load() }
                    }
                    if panel.showsChart, let history {
                        MetricChart(history: history, errors: model.outcome?.historyErrors ?? [], now: now,
                                    metric: $metric, selectedDay: $selectedDay)
                    }
                    PlanUpdateSection()
                    WorkoutSection(readiness: readiness, assignment: assignment)
                    LastWorkoutSection(record: records.records.first)
                }
                // Как у системного заголовка и остальных вкладок. В прототипе поля 24, но заголовок
                // там свой; у системного отступ не настраивается, и текст стоял бы на 8 правее его.
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                .fitsScreenWidth()
                .background(alignment: .top) {
                    if case .zone(let zone) = panel { DayGlow(zone: zone).id(zone) }
                }
            }
            .defaultScrollAnchor(anchor)
            .refreshable {
                refreshNow()
                // Отдельная задача: перерисовка экрана может отменить задачу самого жеста,
                // и загрузка оборвалась бы на полпути.
                await Task { await model.load() }.value
            }
            .background(Theme.background)
            .navigationTitle("Сегодня")
        }
        // Номер дня отсчитывается от сегодня: после полуночи он значил бы уже другой день.
        .onChange(of: ReadinessModel.calendarNow().startOfDay(for: now)) { selectedDay = nil }
    }

    private var trainingDays: Set<Int> {
        ReadinessHistory.trainingDays(records.records.compactMap(CompletedSession.init).map(\.date),
                                      now: now, calendar: ReadinessModel.calendarNow())
    }
}

/// Верх экрана светится цветом дня. Лежит в прокручиваемом содержимом и уходит вместе с ним.
private struct DayGlow: View {
    let zone: ReadinessZone
    @State private var isShown = false
    /// На столько свечение поднято над содержимым: примерно строка состояния и крупный заголовок.
    /// Точность не нужна, край экрана закрывает max ниже.
    private static let lift: CGFloat = 150
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = Theme.zone(zone)
        EllipticalGradient(stops: [.init(color: color.opacity(0.34), location: 0),
                                   .init(color: color.opacity(0.10), location: 0.48),
                                   .init(color: color.opacity(0), location: 0.78)],
                           center: .top, startRadiusFraction: 0, endRadiusFraction: 1)
            .scaleEffect(x: 1.3)
            .frame(height: 430)
            .opacity(isShown ? 1 : 0)
            // Верх свечения не опускается ниже края экрана ни при какой прокрутке, даже когда
            // содержимое оттянуто вниз: иначе над ним видна чёрная полоса с ровной границей.
            // Положение берётся в момент отрисовки и не запоминается: зона может прийти,
            // когда экран уже прокручен.
            .visualEffect { [lift = Self.lift] content, proxy in
                content.offset(y: -max(proxy.frame(in: .global).minY, lift))
            }
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 1.1)) { isShown = true }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Дни словами. Язык задан явно: в телефоне может стоять другой, а тексты приложения русские.
enum DayName {
    private static let russian = Locale(identifier: "ru_RU")

    static func date(_ offset: Int, from now: Date) -> Date {
        ReadinessModel.calendarNow().date(byAdding: .day, value: offset, to: now) ?? now
    }

    /// «Среда, 23 декабря»
    static func full(_ date: Date) -> String {
        let text = date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(russian))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// «23 декабря»
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(russian))
    }

    /// «23 дек»
    static func short(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).locale(russian)).replacingOccurrences(of: ".", with: "")
    }

    /// «ср»
    static func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).locale(russian))
    }
}

// MARK: - Последняя тренировка

private struct LastWorkoutSection: View {
    let record: Recording.SessionOverview?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Последняя тренировка")
            Group {
                if let record {
                    NavigationLink {
                        RecordDetailScreen(folderName: record.folderName)
                    } label: {
                        RecordCard(record: record)
                    }
                    .buttonStyle(.plain)
                } else {
                    Card {
                        Text("Тренировок пока нет")
                            .font(.headline)
                        Text("Записи придут с часов сами.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
    }
}
