import Foundation

// Кто записал образец «Здоровья» и кому верить, если источников несколько.
//
// Одно и то же меряют часы, сторонние приложения и человек, который ввёл число руками.
// Смешивать их в одной норме нельзя: у каждого свой способ счёта, и смена источника
// выглядела бы как изменение состояния.

enum SampleOrigin: Sendable, Equatable, CaseIterable {
    /// Записали сами часы Apple.
    case watch
    /// Записала система Apple, но не на часах или неизвестно где (у iPhone это оценка сна
    /// по расписанию, у старых образцов устройство не указано).
    case system
    /// Стороннее приложение или ручной ввод.
    case other

    /// - Parameters:
    ///   - bundleIdentifier: `HKSource.bundleIdentifier`.
    ///   - productType: `HKSourceRevision.productType`, например «Watch5,9».
    init(bundleIdentifier: String, productType: String?) {
        // com.apple.Health с заглавной буквы это само приложение «Здоровье»: так помечен ручной ввод.
        guard bundleIdentifier.hasPrefix("com.apple."), bundleIdentifier != "com.apple.Health" else {
            self = .other
            return
        }
        self = productType?.hasPrefix("Watch") == true ? .watch : .system
    }
}

extension ReadinessInput {
    /// Замеры одного происхождения: системы Apple, если они есть, иначе остальных.
    ///
    /// Выбор один на весь период, а не на каждый день: норма и сегодняшнее значение должны
    /// быть сняты одинаково. Часы и система здесь вместе: сам iPhone вариабельность и пульс
    /// покоя не измеряет.
    /// - Parameter systemKnown: замеры системы уже нашлись в другом чтении того же показателя.
    static func preferred<Item>(_ items: [Item], systemKnown: Bool = false,
                                origin: (Item) -> SampleOrigin) -> [Item] {
        let system = items.filter { origin($0) != .other }
        return system.isEmpty && !systemKnown ? items : system
    }

    /// Интервалы сна для расчёта: каждая ночь от часов, если они записали её целиком.
    ///
    /// Сон в часах, а не в отклонениях от нормы, поэтому здесь источник выбирается по ночам:
    /// часы сели в час ночи, а другое приложение записало сон до утра, верим ему.
    /// Если целой ночи нет ни у кого, остаётся всё: расчёт сам решит, что данных мало.
    static func sleepIntervals(_ spans: [SleepSpan], day: Date, calendar: Calendar) -> [DateInterval] {
        let nights = Dictionary(grouping: spans) {
            ReadinessDays.nightOffset(ofSleepStart: $0.start, from: day, calendar: calendar)
        }
        return nights.sorted { $0.key < $1.key }.flatMap { _, night in
            for group in [night.filter { $0.origin == .watch }, night.filter { $0.origin != .watch }] {
                let intervals = asleepIntervals(group)
                if ReadinessDays.mainSleepSeconds(intervals) != nil { return intervals }
            }
            return asleepIntervals(night)
        }
    }
}
