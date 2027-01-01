import Foundation

// Точность счёта повторений по упражнениям (п. 3.4). Насчитанное берётся из записи, как было
// на часах, а не пересчитывается.

struct CountingTable: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var exercise: String
        var sets = 0
        var counted = 0
        var confirmed = 0
        var exact = 0
        var errorSum = 0
        var absoluteErrorSum = 0

        var meanError: Double { Double(errorSum) / Double(max(sets, 1)) }
        var meanAbsoluteError: Double { Double(absoluteErrorSum) / Double(max(sets, 1)) }
    }

    enum Exclusion: String, CaseIterable, Sendable {
        case custom = "своё упражнение"
        case noCounter = "счётчика не было"
        case notConfirmed = "нет подтверждённого числа"
    }

    static let warning = "Подтверждённое число часы подставляют из счётчика. Пользователь мог подтвердить "
        + "его не глядя, поэтому настоящая ошибка может быть больше."

    var lines: [Line] = []
    var excluded: [Exclusion: Int] = [:]
    var total = 0

    init(_ sessions: [ResearchSession]) {
        var byExercise: [String: Line] = [:]
        for set in sessions.flatMap(\.sets) {
            let row = set.row
            total += 1
            guard row.isCountingSample, let counted = row.repsCounted, let actual = row.repsActual else {
                let reason: Exclusion = !Recording.isKnownExercise(row.exercise) ? .custom
                    : row.repsCounted == nil ? .noCounter : .notConfirmed
                excluded[reason, default: 0] += 1
                continue
            }
            var line = byExercise[row.exercise] ?? Line(exercise: row.exercise)
            line.sets += 1
            line.counted += counted
            line.confirmed += actual
            line.exact += counted == actual ? 1 : 0
            line.errorSum += counted - actual
            line.absoluteErrorSum += abs(counted - actual)
            byExercise[row.exercise] = line
        }
        lines = Recording.knownExerciseCodes.compactMap { byExercise[$0] }
    }
}
