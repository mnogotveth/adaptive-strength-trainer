import Foundation

// Вес текстом: показать килограммы и разобрать то, что ввёл человек.
// Свой разбор вместо Double(text): Double понимает «1e3», «nan» и «-5», а запятую,
// которую ставит русская клавиатура, не понимает.

enum WeightText {
    /// Вес для экрана: до двух знаков после запятой, без хвостовых нулей («100», «77,5», «21,25»).
    /// Два знака нужны для микроблинов 0,25 кг.
    static func kilograms(_ x: Double) -> String {
        var s = String(format: "%.2f", x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s.replacingOccurrences(of: ".", with: ",")
    }

    /// Число из поля ввода: цифры и не больше одной запятой или точки, пробелы по краям.
    /// Всё остальное nil: лучше попросить ввести заново, чем угадать вес на штанге.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var separators = 0
        var digits = 0
        for character in trimmed.unicodeScalars {
            switch character {
            case "0"..."9": digits += 1
            case ",", ".": separators += 1
            default: return nil
            }
        }
        guard digits > 0, separators <= 1,
              let value = Double(trimmed.replacingOccurrences(of: ",", with: ".")),
              value.isFinite else { return nil }
        return value
    }

    /// Плановый вес из поля ввода: границы упражнения, затем ближайшая ступень его сетки
    /// (для штанги «61» даёт 60). Границы проверяются до округления: 19 кг это ошибка ввода,
    /// а не просьба поставить гриф.
    static func planWeight(fromInput text: String, for exercise: TrainingExercise) -> Double? {
        guard let value = parse(text), exercise.weightGrid.planRange.contains(value) else { return nil }
        return exercise.nearestPlanWeight(value)
    }
}
