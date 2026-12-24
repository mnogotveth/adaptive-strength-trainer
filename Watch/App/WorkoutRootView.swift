// Корневой вид часов: выбирает экран по состоянию сеанса и сообщает очереди
// записи о смене состояния приложения.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct WorkoutRootView: View {
    @ObservedObject var controller: WorkoutController
    /// Отправка записей на iPhone. Отдельно от контроллера: тренировка об
    /// отправке ничего не знает, их связывает только этот вид.
    @ObservedObject var sender: SessionSender
    @ObservedObject var assignments: AssignmentStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        WorkoutScreens(controller: controller, sender: sender, assignments: assignments)
        // Состояние приложения пишется в журнал: потом по нему отдельно
        // измеряется частота замеров при включённом экране и при опущенной руке.
        // `initial: true`: контроллер узнаёт состояние сразу, а не с первой
        // смены, и пишет его в начале каждой записи.
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            controller.scenePhaseChanged(to: newPhase)
            // Приложение снова на экране: досылается то, что не ушло раньше.
            // Но не посреди тренировки: активным приложение становится при
            // каждом подъёме запястья, а просмотр папок и постановка больших
            // файлов в очередь во время записи движения ни к чему. После
            // тренировки досылку запускает обработчик ниже.
            if newPhase == .active, Transfer.canStartSending(during: controller.snapshot.phase) {
                sender.sendPending()
            }
        }
        // Тренировка закрыта, у итога появилось имя папки: запись сразу
        // ставится в очередь на iPhone.
        .onChange(of: controller.summary?.folderName) { _, folderName in
            if folderName != nil {
                sender.sendPending()
            }
        }
    }
}

struct WorkoutScreens: View {
    let controller: WorkoutController
    let sender: SessionSender
    let assignments: AssignmentStore

    var body: some View {
        NavigationStack {
            CurrentScreen(controller: controller, sender: sender, assignments: assignments)
        }
    }
}

/// Экран целиком определяется состоянием регистратора: показать экран подхода, когда
/// запись подхода не идёт, нельзя.
struct CurrentScreen: View {
    @ObservedObject var controller: WorkoutController
    let sender: SessionSender
    let assignments: AssignmentStore

    var body: some View {
        switch controller.snapshot.phase {
        case .notStarted:
            StartScreen(controller: controller, sender: sender, assignments: assignments)
        case .betweenSets:
            BetweenSetsScreen(controller: controller)
        case .inSet:
            SetScreen(controller: controller)
        case .labeling:
            SetLabelScreen(controller: controller)
        case .finished:
            SummaryScreen(controller: controller, sender: sender)
        }
    }
}
