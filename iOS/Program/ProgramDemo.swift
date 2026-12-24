// Аргументы запуска для снимков «Программы»: день, выбранное число, открытый лист.
//   -demoScreen program -demoDayIndex 1 -demoItem 0 -demoNumber weight
//   -demoSheet picker|title|weight|technique, -demoQuery бицепс, -demoNewDay yes, -demoSave failed, -demoDays 7,
//   крупный шрифт: -UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL
// Отдельно от DemoMode, чтобы состояния одного экрана не разрастались в общем файле.

#if DEBUG
import Foundation

struct ProgramDemo {
    enum Sheet: String { case picker, title, weight, technique }

    let day: Int
    let item: Int
    let number: PlanNumber?
    let sheet: Sheet?
    let query: String
    let isNewDay: Bool
    let failsToSave: Bool
    /// Сколько дней в программе; 0: обычные три.
    let days: Int

    static let current: ProgramDemo? = DemoMode.current.map { ProgramDemo(screen: $0.screen) }

    private init(screen: DemoMode.Screen) {
        // Аргументы «-ключ значение» система сама кладёт в UserDefaults, в отдельный слой,
        // который действует только этот запуск.
        let defaults = UserDefaults.standard
        day = defaults.string(forKey: "demoDayIndex").flatMap(Int.init) ?? (screen == .dayOwn ? 2 : 0)
        item = defaults.integer(forKey: "demoItem")
        number = defaults.string(forKey: "demoNumber").flatMap(PlanNumber.init)
        sheet = defaults.string(forKey: "demoSheet").flatMap(Sheet.init)
        query = defaults.string(forKey: "demoQuery") ?? ""
        isNewDay = defaults.bool(forKey: "demoNewDay")
        failsToSave = defaults.string(forKey: "demoSave") == "failed"
        days = min(defaults.integer(forKey: "demoDays"), PlanLimits.days.upperBound)
    }

    /// Своё хранилище, если обычного демонстрационного мало; иначе nil.
    @MainActor
    func store() -> PlanStore? {
        if failsToSave { return failingStore() }
        guard days > 0 else { return nil }
        var program = DemoMode.program
        program.days = (0..<days).map { index in
            let day = program.days[index % program.days.count]
            // Названия длинные нарочно: на них проверяется переключатель.
            return TrainingDay(id: index < program.days.count ? day.id : UUID(), title: "Ноги и спина, неделя \(index + 1)",
                               exercises: day.exercises.map { item in
                var item = item
                item.id = UUID()
                return item
            })
        }
        return PlanStore(demoProfile: DemoMode.profile, program: program)
    }

    /// Настоящее хранилище в папке, куда уже нельзя писать: ошибка записи получается
    /// тем же путём, что и на телефоне.
    @MainActor
    private func failingStore() -> PlanStore {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("demo-" + UUID().uuidString, isDirectory: true)
        let store = PlanStore(folder: folder)
        store.loadIfNeeded()
        store.start(profile: DemoMode.profile, program: DemoMode.program)
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        return store
    }
}
#endif
