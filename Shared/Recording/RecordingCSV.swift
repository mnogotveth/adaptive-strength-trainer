import Foundation

// CSV по RFC 4180 (https://www.rfc-editor.org/rfc/rfc4180) с одним
// отступлением: конец строки `\n`, а не `\r\n`. pandas и модуль csv в Python
// читают оба варианта, а `\n` проще и на байт короче.
//
// Правила записи: UTF-8 без BOM, поля через запятую, без пробелов вокруг,
// первая строка всегда заголовок. Поле берётся в кавычки, если в нём есть
// запятая, кавычка, `\n` или `\r`; кавычка внутри удваивается. Пустое поле
// значит «нет значения».

extension Recording {
    /// Строка одного из файлов записи (motion, heart_rate, sets, events).
    ///
    /// Договорённость: всё, что `csvFields()` согласился записать,
    /// `init(csvFields:line:)` обязан прочитать. Если строку нельзя записать
    /// честно (например, время NaN), `csvFields()` возвращает nil, и писатель
    /// считает её пропущенной, а не пишет поле, которое потом не разберётся.
    protocol Row {
        /// Имена столбцов в порядке записи.
        static var header: [String] { get }
        /// Поля строки (ещё без экранирования) или nil, если строку нельзя
        /// записать (обязательное поле не конечное или пустое).
        func csvFields() -> [String]?
        /// Разбор строки. Что `fields.count == header.count`, проверяет
        /// вызывающий (`parseCSV`); `line` нужен только для текста ошибок.
        init(csvFields fields: [String], line: Int) throws
    }

    /// Одна запись CSV: поля и номер физической строки, с которой она
    /// начинается (запись с переводом строки в кавычках занимает несколько).
    struct CSVRecord: Equatable, Sendable {
        let line: Int
        let fields: [String]
    }

    // Байты-разделители. Все они ASCII, а в UTF-8 байты ASCII никогда не
    // встречаются внутри многобайтных символов, поэтому текст можно резать
    // по байтам, не разбирая буквы.
    private static let comma = UInt8(ascii: ",")
    private static let quote = UInt8(ascii: "\"")
    private static let lineFeed = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")

    /// Экранирование поля по RFC 4180.
    ///
    /// Проверка идёт по байтам UTF-8, а не по символам Swift: для Swift пара
    /// `\r\n` это один символ, не равный ни `\r`, ни `\n`, и проверка по
    /// символам пропустила бы такое поле без кавычек.
    static func csvEscape(_ field: String) -> String {
        let bytes = Array(field.utf8)
        let needsQuotes = bytes.contains { byte in
            byte == comma || byte == quote || byte == lineFeed || byte == carriageReturn
        }
        guard needsQuotes else { return field }
        var escaped: [UInt8] = [quote]
        escaped.reserveCapacity(bytes.count + 2)
        for byte in bytes {
            // Кавычка внутри поля удваивается: say "hi" -> "say ""hi""".
            if byte == quote { escaped.append(quote) }
            escaped.append(byte)
        }
        escaped.append(quote)
        return String(decoding: escaped, as: UTF8.self)
    }

    /// Поля через запятую, каждое через `csvEscape`, в конце `\n`.
    static func csvLine(_ fields: [String]) -> String {
        fields.map(csvEscape).joined(separator: ",") + "\n"
    }

    /// Состояния автомата разбора.
    private enum ParserState {
        /// В начале поля: ещё ничего не прочитано.
        case fieldStart
        /// Внутри поля без кавычек.
        case unquoted
        /// Внутри поля в кавычках.
        case quoted
        /// В поле в кавычках встретилась кавычка: это либо удвоенная кавычка,
        /// либо закрывающая (решает следующий байт).
        case quoteInQuoted
    }

    /// Все записи файла, включая заголовок. Пустые данные дают пустой массив.
    ///
    /// Разбор идёт по байтам автоматом из четырёх состояний (`ParserState`).
    /// Номер физической строки растёт на каждом `\n`, в том числе внутри
    /// кавычек, поэтому номер строки в ошибке совпадает с тем, что показывает
    /// текстовый редактор. Последняя запись может не заканчиваться `\n`
    /// (RFC 4180 это разрешает); сразу после `\n` в конце файла новой записи нет.
    static func csvRecords(from data: Data) throws -> [CSVRecord] {
        var records: [CSVRecord] = []
        var fields: [String] = []
        var field: [UInt8] = []
        var state = ParserState.fieldStart
        var line = 1
        var recordLine = 1
        // Был ли с начала текущей записи хоть один байт: если файл кончается
        // сразу после `\n`, незаконченной записи нет.
        var recordHasBytes = false

        func finishField() throws {
            guard let text = String(bytes: field, encoding: .utf8) else {
                throw FormatError.invalidUTF8(line: recordLine)
            }
            fields.append(text)
            field.removeAll(keepingCapacity: true)
        }

        func finishRecord() {
            records.append(CSVRecord(line: recordLine, fields: fields))
            fields = []
            line += 1
            recordLine = line
            recordHasBytes = false
            state = .fieldStart
        }

        for byte in data {
            recordHasBytes = true
            switch state {
            case .fieldStart:
                if byte == quote {
                    state = .quoted
                } else if byte == comma {
                    try finishField()
                } else if byte == lineFeed {
                    try finishField()
                    finishRecord()
                } else {
                    field.append(byte)
                    state = .unquoted
                }
            case .unquoted:
                if byte == comma {
                    try finishField()
                    state = .fieldStart
                } else if byte == lineFeed {
                    try finishField()
                    finishRecord()
                } else if byte == quote {
                    throw FormatError.malformedQuotes(line: recordLine)
                } else {
                    field.append(byte)
                }
            case .quoted:
                if byte == quote {
                    state = .quoteInQuoted
                } else {
                    // Перевод строки внутри кавычек входит в поле, но строка
                    // файла всё равно сменилась.
                    if byte == lineFeed { line += 1 }
                    field.append(byte)
                }
            case .quoteInQuoted:
                if byte == quote {
                    field.append(quote)
                    state = .quoted
                } else if byte == comma {
                    try finishField()
                    state = .fieldStart
                } else if byte == lineFeed {
                    try finishField()
                    finishRecord()
                } else {
                    throw FormatError.malformedQuotes(line: recordLine)
                }
            }
        }

        if state == .quoted {
            throw FormatError.unterminatedQuote(line: recordLine)
        }
        if recordHasBytes {
            try finishField()
            finishRecord()
        }
        return records
    }

    /// Заголовок и строки. Строки, которые нельзя записать (`csvFields()`
    /// вернул nil), пропускаются.
    static func csvData<R: Row>(_ rows: [R]) -> Data {
        var text = csvLine(R.header)
        for row in rows {
            if let fields = row.csvFields() {
                text += csvLine(fields)
            }
        }
        return Data(text.utf8)
    }

    /// Строгий разбор файла: заголовок должен совпасть с `R.header` целиком,
    /// в каждой записи столько полей, сколько столбцов.
    static func parseCSV<R: Row>(_ type: R.Type, from data: Data) throws -> [R] {
        let records = try csvRecords(from: data)
        guard let header = records.first else { throw FormatError.missingHeader }
        guard header.fields == R.header else {
            throw FormatError.unexpectedHeader(expected: R.header, found: header.fields)
        }
        var rows: [R] = []
        rows.reserveCapacity(records.count - 1)
        for record in records.dropFirst() {
            guard record.fields.count == R.header.count else {
                throw FormatError.wrongFieldCount(line: record.line,
                                                  expected: R.header.count,
                                                  found: record.fields.count)
            }
            rows.append(try R(csvFields: record.fields, line: record.line))
        }
        return rows
    }
}
