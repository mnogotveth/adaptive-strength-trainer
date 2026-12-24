import Foundation

// Хранение анкеты, программы и задания в JSON. Главное правило: нечитаемый файл никогда не затирается молча.

/// Документ с версией. В JSON ключ format_version.
protocol PlanDocument: Codable, Sendable, Equatable {
    /// Версии, которые приложение читает.
    static var supportedVersions: ClosedRange<Int> { get }
    /// Версия, с которой документ пишется: наименьшая, в которую помещается его содержание.
    /// Тогда документ без новых возможностей по-прежнему читает и старое приложение.
    var formatVersion: Int { get }
    /// Причина по-русски или nil, если документ верен.
    var validationError: String? { get }
}

extension ReserveMark: Codable {
    /// В файле строка «0», «1-2» или «3+», как в sets.csv. Числовой rawValue здесь ловушка:
    /// 1 значит «1-2», а 2 значит «3+».
    var code: String {
        switch self {
        case .zero: Recording.RepsInReserve.zero.rawValue
        case .oneOrTwo: Recording.RepsInReserve.oneOrTwo.rawValue
        case .threeOrMore: Recording.RepsInReserve.threeOrMore.rawValue
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let mark = Self.allCases.first(where: { $0.code == text }) else {
            throw DecodingError.dataCorruptedError(in: container,
                                                   debugDescription: "неизвестный запас повторений «\(text)»")
        }
        self = mark
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}

enum PlanJSON {
    enum FormatError: Error, Equatable {
        case notJSON(String)
        /// supported это самая новая из понятных версий.
        case unsupportedVersion(found: Int, supported: Int)
        /// Нарушены ограничения, не разобрались поля или файл не прочитался.
        case invalid(String)
    }

    /// Три разных исхода чтения. «Файла нет» это обычный первый запуск, а «не читается»
    /// требует сохранить файл и сказать человеку: смешивать их нельзя.
    enum LoadOutcome<T: PlanDocument>: Equatable {
        case missing
        case loaded(T)
        case unreadable(FormatError)
    }

    /// Только версия, без остального документа.
    private struct VersionProbe: Decodable {
        let formatVersion: Int
        enum CodingKeys: String, CodingKey { case formatVersion = "format_version" }
    }

    static func encode<T: PlanDocument>(_ document: T) throws -> Data {
        try check(document)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    /// Сначала версия: документ другой версии может быть устроен иначе, и «версия 3, умею 2»
    /// понятнее, чем «нет поля days».
    static func decode<T: PlanDocument>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let version: Int
        do {
            version = try decoder.decode(VersionProbe.self, from: data).formatVersion
        } catch DecodingError.dataCorrupted(let context) where context.codingPath.isEmpty {
            throw FormatError.notJSON(context.debugDescription)
        } catch {
            throw FormatError.invalid("нет верного format_version: \(error)")
        }
        guard T.supportedVersions.contains(version) else {
            throw FormatError.unsupportedVersion(found: version, supported: T.supportedVersions.upperBound)
        }
        let document: T
        do {
            document = try decoder.decode(T.self, from: data)
        } catch {
            throw FormatError.invalid(String(describing: error))
        }
        try check(document)
        return document
    }

    static func load<T: PlanDocument>(_ type: T.Type, at url: URL) -> LoadOutcome<T> {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .unreadable(.invalid("файл не прочитан: \(error.localizedDescription)"))
        }
        do {
            return .loaded(try decode(type, from: data))
        } catch let error as FormatError {
            return .unreadable(error)
        } catch {
            return .unreadable(.invalid(error.localizedDescription))
        }
    }

    /// Атомарная запись: система пишет рядом и подменяет файл целиком, поэтому обрыв
    /// оставит прежний файл, а не половину нового.
    static func save<T: PlanDocument>(_ document: T, to url: URL) throws {
        let data = try encode(document)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Убирает нечитаемый файл в сторону: program.json становится program.broken.json.
    /// Прежняя такая копия заменяется: нужна последняя, а не их коллекция.
    static func setAsideBroken(at url: URL) throws -> URL {
        let name = url.deletingPathExtension().lastPathComponent + ".broken." + url.pathExtension
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        // Сначала убедиться, что есть что переносить: иначе ошибка оставила бы нас
        // и без файла, и без прежней копии.
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileNoSuchFile) }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }

    /// Проверка и перед записью, и после чтения: неверный документ не попадёт ни на диск, ни на экран.
    private static func check<T: PlanDocument>(_ document: T) throws {
        guard T.supportedVersions.contains(document.formatVersion) else {
            throw FormatError.unsupportedVersion(found: document.formatVersion,
                                                 supported: T.supportedVersions.upperBound)
        }
        if let error = document.validationError { throw FormatError.invalid(error) }
    }
}

extension PlanJSON.FormatError {
    /// Короткая причина для экрана, без подробностей декодера.
    var userText: String {
        switch self {
        case .notJSON: "файл повреждён"
        case .unsupportedVersion(let found, let supported): "версия формата \(found), приложение понимает \(supported)"
        case .invalid: "данные в файле неверны"
        }
    }
}
