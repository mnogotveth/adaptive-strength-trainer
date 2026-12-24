import Foundation

// Какой день программы следующий.
// День угадывается по упражнениям в записях (по событию set_plan точнее, это следующий шаг): чистая функция
// от программы и списка записей, без сохранённого указателя, который мог бы разойтись
// с записями.

/// Прошедшая тренировка: когда и какие упражнения.
struct CompletedSession: Sendable, Equatable {
    var date: Date
    var exerciseCodes: [String]

    init(date: Date, exerciseCodes: [String]) {
        self.date = date
        self.exerciseCodes = exerciseCodes
    }

    /// nil без даты или без подходов: пустая запись это не тренировка.
    init?(_ overview: Recording.SessionOverview) {
        guard let date = overview.startDate, let sets = overview.sets, !sets.isEmpty else { return nil }
        self.init(date: date, exerciseCodes: overview.exercises)
    }
}

enum ProgramCycle {
    /// День, который должен идти следующим. nil только для программы без дней.
    static func nextDay(in program: TrainingProgram, sessions: [CompletedSession]) -> TrainingDay? {
        let days = program.days
        guard !days.isEmpty else { return nil }
        let codes = days.map { Set($0.exercises.map(\.exercise.code)) }
        // Ожидаемый день; если его удалили, круг начинается с первого.
        var pointer = days.firstIndex { $0.id == program.cycleStart.dayID } ?? 0

        // При одинаковом времени порядок задаёт состав: ответ не должен зависеть
        // от порядка массива.
        let ordered = sessions
            .filter { $0.date >= program.cycleStart.date }
            .sorted { ($0.date, $0.exerciseCodes.joined(separator: " ")) < ($1.date, $1.exerciseCodes.joined(separator: " ")) }

        for session in ordered {
            let done = Set(session.exerciseCodes)
            var best: (index: Int, common: Int)?
            // Перебор от ожидаемого дня по кругу со строгим «больше»: при равенстве
            // выигрывает тот, что ближе к ожидаемому. Дни с одинаковым набором иначе
            // не различить.
            for step in days.indices {
                let index = (pointer + step) % days.count
                let common = codes[index].intersection(done).count
                if common > (best?.common ?? 0) { best = (index, common) }
            }
            // Ничего общего с программой: тренировка была не по ней, круг не двигаем.
            guard let best else { continue }
            pointer = (best.index + 1) % days.count
        }
        return days[pointer]
    }
}
