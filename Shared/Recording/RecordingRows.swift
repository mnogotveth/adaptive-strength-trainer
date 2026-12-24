import Foundation

// Строки четырёх CSV-файлов сеанса.
//
// У MotionRow, HeartRateRow и SetRow разбор (`init(csvFields:line:)`) объявлен
// в extension, а не в теле структуры: иначе Swift перестал бы создавать
// поэлементный инициализатор (с nil по умолчанию для необязательных полей),
// которым пользуются код часов и самотест.

extension Recording {
    /// Один замер `CMDeviceMotion`, motion.csv.
    ///
    /// Значения пишутся как есть, без смены знака и пересчёта: знак
    /// `userAcceleration` разобран в docs/research/coremotion-sign.md, а
    /// исследованию нужны сырые данные. Нечисловое значение датчика пишется
    /// пустым полем и читается как nil.
    struct MotionRow: Row, Equatable, Sendable {
        /// Секунды от начала сеанса (`CMLogItem.timestamp` через якорь).
        var t: Double
        /// `userAcceleration`, g.
        var uaX: Double?
        var uaY: Double?
        var uaZ: Double?
        /// `gravity`, g.
        var gX: Double?
        var gY: Double?
        var gZ: Double?
        /// `rotationRate`, рад/с.
        var rrX: Double?
        var rrY: Double?
        var rrZ: Double?

        static var header: [String] {
            ["t", "ua_x", "ua_y", "ua_z", "g_x", "g_y", "g_z", "rr_x", "rr_y", "rr_z"]
        }

        func csvFields() -> [String]? {
            let time = Recording.formatFixed(t, decimals: Decimals.time)
            // Пустая строка у обязательного поля значит NaN, бесконечность или
            // число за пределами формата: такую строку не пишем вовсе.
            guard !time.isEmpty else { return nil }
            let values = [uaX, uaY, uaZ, gX, gY, gZ, rrX, rrY, rrZ]
            return [time] + values.map { Recording.formatFixed($0, decimals: Decimals.motion) }
        }
    }

    /// Один замер пульса, heart_rate.csv. Оба поля обязательны.
    struct HeartRateRow: Row, Equatable, Sendable {
        /// Секунды от начала сеанса (дата замера HealthKit через якорь).
        var t: Double
        /// Удары в минуту.
        var bpm: Double

        static var header: [String] { ["t", "bpm"] }

        func csvFields() -> [String]? {
            let time = Recording.formatFixed(t, decimals: Decimals.time)
            let rate = Recording.formatFixed(bpm, decimals: Decimals.bpm)
            guard !time.isEmpty, !rate.isEmpty else { return nil }
            return [time, rate]
        }
    }

    /// Один подход, sets.csv. Строка пишется после подписи подхода
    /// пользователем; границы подхода дублируются в events.csv, чтобы не
    /// потеряться, если приложение упадёт до подписи.
    struct SetRow: Row, Equatable, Sendable {
        /// Номер подхода в сеансе, с 1.
        var setNumber: Int
        /// Код упражнения (`knownExerciseCodes` или любой другой непустой).
        var exercise: String
        /// Вес, кг; nil, если не указан.
        var weightKg: Double?
        /// Нажатие «начать подход», секунды от начала сеанса.
        var tStart: Double
        /// Нажатие «конец подхода», секунды от начала сеанса.
        var tEnd: Double
        /// Насчитано автоматически; nil, если счётчика не было.
        var repsCounted: Int?
        /// Поправлено пользователем; nil, если подход не подписан.
        var repsActual: Int?
        /// Запас повторений; nil, если подход не подписан.
        var rir: RepsInReserve?

        static var header: [String] {
            ["set", "exercise", "weight_kg", "t_start", "t_end", "reps_counted", "reps_actual", "rir"]
        }

        func csvFields() -> [String]? {
            guard setNumber >= 1, !exercise.isEmpty else { return nil }
            if let repsCounted, repsCounted < 0 { return nil }
            if let repsActual, repsActual < 0 { return nil }
            let start = Recording.formatFixed(tStart, decimals: Decimals.time)
            let end = Recording.formatFixed(tEnd, decimals: Decimals.time)
            guard !start.isEmpty, !end.isEmpty else { return nil }
            return [
                String(setNumber),
                exercise,
                Recording.formatFixed(weightKg, decimals: Decimals.weight),
                start,
                end,
                repsCounted.map { String($0) } ?? "",
                repsActual.map { String($0) } ?? "",
                rir?.rawValue ?? "",
            ]
        }
    }

    /// Одно событие, events.csv. Пишется сразу в момент события: это журнал,
    /// он переживает падение приложения.
    struct EventRow: Row, Equatable, Sendable {
        /// Секунды от начала сеанса.
        var t: Double
        /// Код события (`EventKind` или любой другой непустой).
        var event: String
        /// Пояснение, может быть пустым; любой текст, экранируется по RFC 4180.
        var detail: String

        init(t: Double, event: String, detail: String = "") {
            self.t = t
            self.event = event
            self.detail = detail
        }

        init(t: Double, kind: EventKind, detail: String = "") {
            self.init(t: t, event: kind.rawValue, detail: detail)
        }

        init(csvFields fields: [String], line: Int) throws {
            let header = Self.header
            let time = try Recording.parseRequiredDouble(fields[0], line: line, column: header[0])
            guard !fields[1].isEmpty else {
                throw FormatError.invalidValue(line: line, column: header[1], text: fields[1])
            }
            self.init(t: time, event: fields[1], detail: fields[2])
        }

        static var header: [String] { ["t", "event", "detail"] }

        func csvFields() -> [String]? {
            let time = Recording.formatFixed(t, decimals: Decimals.time)
            guard !time.isEmpty, !event.isEmpty else { return nil }
            return [time, event, detail]
        }
    }
}

extension Recording.MotionRow {
    init(csvFields fields: [String], line: Int) throws {
        let header = Self.header
        func optional(_ index: Int) throws -> Double? {
            try Recording.parseOptionalDouble(fields[index], line: line, column: header[index])
        }
        self.init(
            t: try Recording.parseRequiredDouble(fields[0], line: line, column: header[0]),
            uaX: try optional(1), uaY: try optional(2), uaZ: try optional(3),
            gX: try optional(4), gY: try optional(5), gZ: try optional(6),
            rrX: try optional(7), rrY: try optional(8), rrZ: try optional(9)
        )
    }
}

extension Recording.HeartRateRow {
    init(csvFields fields: [String], line: Int) throws {
        let header = Self.header
        self.init(
            t: try Recording.parseRequiredDouble(fields[0], line: line, column: header[0]),
            bpm: try Recording.parseRequiredDouble(fields[1], line: line, column: header[1])
        )
    }
}

extension Recording.SetRow {
    /// Годится ли подход для оценки точности счётчика: упражнение базовое и счётчик работал.
    ///
    /// Единственное место с этим правилом: любой расчёт точности обязан брать подходы отсюда.
    /// У своих упражнений счёта нет, и пустое число, принятое за 0, испортило бы итог.
    var isCountingSample: Bool {
        Recording.isKnownExercise(exercise) && repsCounted != nil
    }

    init(csvFields fields: [String], line: Int) throws {
        // Поля разбираются по порядку столбцов, чтобы ошибка называла первый
        // неверный столбец слева.
        let header = Self.header
        let setNumber = try Recording.parseRequiredInt(fields[0], minimum: 1, line: line, column: header[0])
        guard !fields[1].isEmpty else {
            throw Recording.FormatError.invalidValue(line: line, column: header[1], text: fields[1])
        }
        let weightKg = try Recording.parseOptionalDouble(fields[2], line: line, column: header[2])
        let tStart = try Recording.parseRequiredDouble(fields[3], line: line, column: header[3])
        let tEnd = try Recording.parseRequiredDouble(fields[4], line: line, column: header[4])
        let repsCounted = try Recording.parseOptionalInt(fields[5], minimum: 0, line: line, column: header[5])
        let repsActual = try Recording.parseOptionalInt(fields[6], minimum: 0, line: line, column: header[6])
        var rir: Recording.RepsInReserve?
        if !fields[7].isEmpty {
            guard let code = Recording.RepsInReserve(rawValue: fields[7]) else {
                throw Recording.FormatError.invalidValue(line: line, column: header[7], text: fields[7])
            }
            rir = code
        }
        self.init(setNumber: setNumber, exercise: fields[1], weightKg: weightKg,
                  tStart: tStart, tEnd: tEnd,
                  repsCounted: repsCounted, repsActual: repsActual, rir: rir)
    }
}
