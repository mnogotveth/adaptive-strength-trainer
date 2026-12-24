// Точка входа приложения «Тренер» для Apple Watch (одна цель, watchOS 7+).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

@main
struct TrainerWatchApp: App {
    /// По одному на приложение: очередь записи с единственным `CMMotionManager`,
    /// единственный делегат связи с iPhone и задание на день, которое нужно им обоим.
    @StateObject private var controller: WorkoutController
    @StateObject private var sender: SessionSender
    @StateObject private var assignments: AssignmentStore

    init() {
        #if DEBUG
        if let demo = WatchDemo.current {
            let store = demo.makeAssignments()
            let controller = demo.makeController()
            let sender = demo.makeSender(store)
            _assignments = StateObject(wrappedValue: store)
            _controller = StateObject(wrappedValue: controller)
            _sender = StateObject(wrappedValue: sender)
            return
        }
        #endif
        // Создаются здесь, а не при первом показе экрана: задание, пришедшее, пока приложение
        // не работало, система отдаёт сразу после активации связи.
        let store = AssignmentStore(folder: AssignmentStore.defaultFolder)
        let controller = WorkoutController(assignments: store)
        let sender = SessionSender(assignments: store, canCleanUp: {
            Transfer.canCleanUp(during: controller.snapshot.phase, isStarting: controller.isStarting)
        })
        _assignments = StateObject(wrappedValue: store)
        _controller = StateObject(wrappedValue: controller)
        _sender = StateObject(wrappedValue: sender)
    }

    var body: some Scene {
        WindowGroup {
            root
                .tint(WatchTheme.accent)
        }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if let demo = WatchDemo.current {
            WatchDemoRoot(demo: demo, controller: controller, sender: sender, assignments: assignments)
        } else {
            WorkoutRootView(controller: controller, sender: sender, assignments: assignments)
        }
        #else
        WorkoutRootView(controller: controller, sender: sender, assignments: assignments)
        #endif
    }
}
