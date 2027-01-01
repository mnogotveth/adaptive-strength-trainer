// Корень интерфейса: анкета при первом запуске, потом четыре вкладки.
// Вкладки через .tabItem (iOS 13+), а не через Tab: Tab появился только в iOS 18,
// а минимальная версия проекта iOS 17.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI
import UIKit

struct RootView: View {
    @Environment(PlanStore.self) private var plan

    var body: some View {
        Group {
            if !plan.isLoaded {
                Theme.background.ignoresSafeArea()
            } else if let setup = PlanSetup.missing(profile: plan.profile, program: plan.program) {
                // Не только первый запуск: один из двух файлов мог не прочитаться.
                OnboardingScreen(setup: setup, profile: plan.profile)
            } else {
                RootTabView()
            }
        }
        .onAppear { plan.loadIfNeeded() }
    }
}

enum RootTab: Hashable {
    case today, progress, program, profile
}

struct RootTabView: View {
    @State private var tab: RootTab
    @EnvironmentObject private var records: RecordsStore
    @Environment(PlanStore.self) private var plan
    @Environment(ReadinessModel.self) private var readiness
    @Environment(\.scenePhase) private var scenePhase
    /// «Сейчас» для сравнения дней. Хранится, а не берётся при каждой отрисовке:
    /// иначе после полуночи экран не узнал бы, что пора перерисоваться.
    @State private var now = Date()

    init(initial: RootTab = .today) {
        _tab = State(initialValue: initial)
    }

    var body: some View {
        let today = readiness.today(at: now)
        // Задание считается здесь, а не на «Сегодня»: программу правят на другой вкладке,
        // а карточка и часы обязаны получить одно и то же.
        let assignment = plan.program.flatMap {
            DayAssignment.next(program: $0, records: records.records, readiness: today, now: now)?
                .withMarks(from: readiness.outcome?.result)
                .withNumbers(from: readiness.outcome?.result, today: today)
        }
        // Пока идёт первый расчёт за день, на часы ничего не уходит: план без зоны пришёл бы
        // туда раньше зоны и остался бы, если приложение сразу закрыли.
        let outgoing = readiness.holdsAssignment(at: now) ? nil : assignment
        TabView(selection: $tab) {
            TodayScreen(readiness: today, assignment: assignment, now: now) { now = Date() }
                .tabItem { Label("Сегодня", systemImage: "figure.strengthtraining.traditional") }
                .tag(RootTab.today)
            ProgressScreen()
                .tabItem { Label("Прогресс", systemImage: "chart.bar.fill") }
                .tag(RootTab.progress)
            ProgramScreen()
                .tabItem { Label("Программа", systemImage: "list.bullet.clipboard") }
                .tag(RootTab.program)
            ProfileScreen()
                .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                .tag(RootTab.profile)
        }
        // Файлы могли прийти, пока приложение было свёрнуто. Здесь, а не на «Прогрессе»:
        // следующий день на «Сегодня» тоже зависит от записей.
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            records.reload()
            plan.applyRecords(records.records, now: Date())
            refresh()
        }
        // Пока приложение открыто: сон и вариабельность доходят с часов не сразу.
        .task(id: scenePhase == .active && readiness.calculatesItself) {
            if scenePhase == .active { await readiness.watchForNewData() }
        }
        // Тренировка закончилась, а телефон в руке: файлы приходят при открытом приложении.
        .onChange(of: records.records) { _, new in
            guard scenePhase == .active else { return }
            plan.applyRecords(new, now: Date())
            refresh()
        }
        // significantTimeChangeNotification по документации приходит в полночь, при переводе
        // часов и смене времени сети. Приходит ли она при смене одного лишь пояса, не
        // проверено, поэтому пояс слушается отдельно.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active { refresh() } else { now = Date() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            now = Date()
        }
        // Только при открытом приложении: в фоне его будят ради файла с часов, и записи
        // тогда ещё не перечитаны. При открытии сменится now, и задание придёт сюда снова.
        .onChange(of: outgoing, initial: true) { _, assignment in
            if scenePhase == .active, let assignment { records.sendToWatch(assignment) }
        }
    }

    /// Обновить «сейчас» и готовность, если пора (`ReadinessRefresh.isNeeded`).
    private func refresh() {
        now = Date()
        readiness.refreshIfNeeded(now: now, trainingStarts: records.records.compactMap(CompletedSession.init).map(\.date))
    }
}

/// Сообщение хранилища анкеты и программы с кнопкой «Скрыть».
struct PlanProblemCard: View {
    @Environment(PlanStore.self) private var plan

    var body: some View {
        if let problem = plan.problem {
            Card {
                ProblemText(problem)
                Button("Скрыть") { plan.problem = nil }
            }
        }
    }
}
