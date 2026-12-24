// Точка входа приложения «Тренер» для iPhone: одно окно и три общих хранилища.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

@main
struct TrainerPhoneApp: App {
    @StateObject private var records: RecordsStore
    @State private var plan: PlanStore
    @State private var readiness: ReadinessModel

    init() {
        #if DEBUG
        if let demo = DemoMode.current {
            let store = demo.makeRecords()
            _records = StateObject(wrappedValue: store)
            _plan = State(initialValue: DemoPlanUpdate.apply(to: demo.makePlan()))
            _readiness = State(initialValue: demo.makeReadiness())
            return
        }
        #endif
        // Хранилище записей создаётся здесь, а не при открытии «Прогресса»: в нём делегат
        // связи с часами, и файлы, доставленные пока приложение не работало, приходят
        // сразу после запуска. Отдельная константа, потому что StateObject сам создал бы
        // объект только при первом показе экрана.
        let store = RecordsStore()
        _records = StateObject(wrappedValue: store)
        _plan = State(initialValue: PlanStore(folder: PlanStore.defaultFolder))
        _readiness = State(initialValue: ReadinessModel())
    }

    var body: some Scene {
        WindowGroup {
            root
                .environmentObject(records)
                .environment(plan)
                .environment(readiness)
                .tint(Theme.accent)
        }
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if let demo = DemoMode.current {
            DemoRoot(demo: demo)
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }
}
