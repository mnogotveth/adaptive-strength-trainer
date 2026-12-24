import Foundation

extension Recording {
    /// 10^d для d = 0...9: точные целые в Double, умножение на них не вносит
    /// своей ошибки сверх обычного округления результата.
    private static let powersOfTen: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9]

    /// Число с фиксированным числом знаков после точки, без учёта локали.
    ///
    /// Зачем своя функция. Форматтеры чисел из Foundation берут десятичный
    /// разделитель из настроек системы: на Mac с русской локалью получится
    /// `0,5`, и CSV сломается (запятая разделяет поля). Здесь текст собирается
    /// из целого числа, поэтому от локали не зависит по построению, а результат
    /// точно предсказуем для проверок.
    ///
    /// Правило: модуль числа умножается на 10^d и округляется к ближайшему
    /// целому (половина от нуля, правило Swift по умолчанию), затем ставится
    /// точка перед последними d цифрами. Минус пишется, только если после
    /// округления осталось ненулевое число: `-0.00004` при 4 знаках даёт
    /// `0.0000`, а не `-0.0000`.
    ///
    /// Пустая строка (в CSV это «нет значения») для nil, NaN, ±∞ и чисел, где
    /// |value·10^d| ≥ 9e15: ближе к 2^53 Double уже не хранит все целые точно.
    /// Для наших величин это недостижимо (время до 7200 с при 6 знаках даёт
    /// 7,2·10^9).
    static func formatFixed(_ value: Double?, decimals: Int) -> String {
        precondition((0...9).contains(decimals), "Число знаков после точки должно быть от 0 до 9")
        guard let value, value.isFinite else { return "" }
        // Округляем модуль, знак добавляем отдельно. Для правила «половина от
        // нуля» это то же, что округлять само число, но так проще не потерять
        // минус и не написать его у нуля.
        let magnitude = (abs(value) * powersOfTen[decimals]).rounded()
        guard magnitude < 9e15 else { return "" }
        let units = UInt64(magnitude)
        let isNegative = value < 0 && units != 0

        var digits = String(units)
        if digits.count < decimals + 1 {
            digits = String(repeating: "0", count: decimals + 1 - digits.count) + digits
        }
        var text = isNegative ? "-" : ""
        if decimals == 0 {
            text += digits
        } else {
            let pointIndex = digits.index(digits.endIndex, offsetBy: -decimals)
            text += digits[..<pointIndex]
            text += "."
            text += digits[pointIndex...]
        }
        return text
    }

    /// Вес для пояснений событий: до двух знаков без хвостовых нулей («60», «62.5», «1.25»).
    /// Точка, а не запятая, как во всей записи.
    static func formatShort(_ value: Double) -> String {
        var text = formatFixed(value, decimals: Decimals.weight)
        guard text.contains(".") else { return text }
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    // Разбор полей CSV. `Double(_:)` и `Int(_:)` из стандартной библиотеки
    // Swift понимают только точку и от локали не зависят. `Double` дополнительно
    // принимает `nan` и `inf`, поэтому результат обязан быть конечным:
    // в наших файлах нечисловое значение пишется пустым полем.

    /// Обязательное число: пустое, нечисловое или бесконечное поле даёт ошибку.
    static func parseRequiredDouble(_ text: String, line: Int, column: String) throws -> Double {
        guard let value = Double(text), value.isFinite else {
            throw FormatError.invalidValue(line: line, column: column, text: text)
        }
        return value
    }

    /// Необязательное число: пустое поле даёт nil, неверный текст даёт ошибку.
    static func parseOptionalDouble(_ text: String, line: Int, column: String) throws -> Double? {
        if text.isEmpty { return nil }
        return try parseRequiredDouble(text, line: line, column: column)
    }

    /// Обязательное целое не меньше `minimum`.
    static func parseRequiredInt(_ text: String, minimum: Int, line: Int, column: String) throws -> Int {
        guard let value = Int(text), value >= minimum else {
            throw FormatError.invalidValue(line: line, column: column, text: text)
        }
        return value
    }

    /// Необязательное целое не меньше `minimum`: пустое поле даёт nil.
    static func parseOptionalInt(_ text: String, minimum: Int, line: Int, column: String) throws -> Int? {
        if text.isEmpty { return nil }
        return try parseRequiredInt(text, minimum: minimum, line: line, column: column)
    }
}
