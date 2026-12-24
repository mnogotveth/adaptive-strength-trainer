import Foundation

/// Передача файлов сеанса с часов на iPhone: всё, что не зависит от
/// WatchConnectivity.
///
/// Сама передача (`WCSession.transferFile`) живёт в коде приложений, а он без
/// Xcode не собирается. Поэтому всё, что можно проверить на Mac, вынесено
/// сюда: подпись файла (metadata), проверка имён, перенос полученного файла
/// на место, состояние отправки и план досылки (TransferPlan.swift).
enum Transfer {
    /// Ключи metadata у `transferFile`. Это договор между двумя приложениями:
    /// менять только вместе (самотест закрепляет строки).
    enum MetadataKey {
        static let folder = "session_folder"
        static let file = "file_name"
    }

    /// Файл в папке сеанса на часах: что уже доставлено. На iPhone не передаётся.
    static let stateFileName = "transfer_state.json"

    /// Наибольшая длина имени файла или папки в байтах UTF-8 (предел APFS).
    static let maxNameBytes = 255

    /// Начало временного имени, под которым полученный файл ждёт замены
    /// прежнего (см. `storeReceivedFile`).
    static let incomingPrefix = ".incoming-"

    /// Какой это файл: папка сеанса и имя файла. Порядок доставки система не
    /// обещает, поэтому каждый файл несёт подпись сам.
    struct FileTag: Equatable, Hashable, Sendable {
        var folderName: String
        var fileName: String
    }

    enum TransferError: Error, Equatable {
        /// У файла нет metadata вовсе.
        case missingMetadata
        case missingKey(String)
        case notAString(key: String)
        /// Имя нельзя подставлять в путь (см. `isSafeName`).
        case unsafeName(key: String, value: String)
        /// Ошибка файловой системы при переносе; внутри её текст.
        case cannotStore(String)
    }

    /// Можно ли подставить имя в путь на диске.
    ///
    /// Имена приходят из metadata, то есть снаружи. Имя `..` или `a/b` увело
    /// бы файл из папки записей, поэтому разрешено только то, что остаётся
    /// одним звеном пути: не пустое, не `.` и не `..`, без `/`, без
    /// управляющих символов (код меньше 0x20), не длиннее 255 байт.
    static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        guard name.utf8.count <= maxNameBytes else { return false }
        return !name.unicodeScalars.contains { $0 == "/" || $0.value < 0x20 }
    }

    /// Metadata для `transferFile`: только строки (годятся типы списка свойств).
    static func metadata(for tag: FileTag) -> [String: Any] {
        [MetadataKey.folder: tag.folderName, MetadataKey.file: tag.fileName]
    }

    /// Разбор metadata полученного файла. Сначала папка, потом файл; лишние
    /// ключи не мешают (будущие версии могут их добавлять).
    static func parseMetadata(_ metadata: [String: Any]?) throws -> FileTag {
        guard let metadata else { throw TransferError.missingMetadata }
        let folder = try safeString(metadata, key: MetadataKey.folder)
        let file = try safeString(metadata, key: MetadataKey.file)
        return FileTag(folderName: folder, fileName: file)
    }

    private static func safeString(_ metadata: [String: Any], key: String) throws -> String {
        guard let value = metadata[key] else { throw TransferError.missingKey(key) }
        guard let text = value as? String else { throw TransferError.notAString(key: key) }
        guard isSafeName(text) else { throw TransferError.unsafeName(key: key, value: text) }
        return text
    }

    /// Кладёт полученный файл в `sessionsRoot/<папка>/<файл>` и возвращает
    /// его новый адрес.
    ///
    /// Вызывается прямо в методе делегата WCSession: система удалит файл из
    /// `Documents/Inbox`, как только метод вернётся. Поэтому функция
    /// синхронная и ничего не откладывает.
    ///
    /// Замена безопасная, в два шага. Сначала файл переносится в папку сеанса
    /// под временным именем `.incoming-<UUID>.tmp` (оно не зависит от имени
    /// файла, поэтому предел длины имени не превышается). Потом временный файл
    /// встаёт на место: если там уже лежит прежний, через
    /// `FileManager.replaceItemAt`, иначе обычным переносом. Прежний файл не
    /// удаляется, пока новый не оказался в папке сеанса: при любой ошибке на
    /// диске остаётся хотя бы один экземпляр.
    ///
    /// Зачем вообще заменять: файлы закрытого сеанса на часах не меняются,
    /// значит повтор несёт то же содержимое, а прежний мог быть обрезан.
    ///
    /// Ошибка первого шага: исходный и прежний файлы на месте. Ошибка второго:
    /// прежний на месте, временный возвращается на исходное место (если не
    /// вышло, удаляется, чтобы в папке сеанса не копился мусор).
    @discardableResult
    static func storeReceivedFile(at source: URL, tag: FileTag, sessionsRoot: URL) throws -> URL {
        // Имена проверяются ещё раз: метку могли собрать и не через parseMetadata.
        guard isSafeName(tag.folderName) else {
            throw TransferError.unsafeName(key: MetadataKey.folder, value: tag.folderName)
        }
        guard isSafeName(tag.fileName) else {
            throw TransferError.unsafeName(key: MetadataKey.file, value: tag.fileName)
        }
        let manager = FileManager.default
        guard manager.fileExists(atPath: source.path) else {
            throw TransferError.cannotStore("нет исходного файла \(source.lastPathComponent)")
        }
        let folder = sessionsRoot.appendingPathComponent(tag.folderName, isDirectory: true)
        let destination = folder.appendingPathComponent(tag.fileName, isDirectory: false)
        let temporary = folder.appendingPathComponent(incomingPrefix + UUID().uuidString + ".tmp",
                                                      isDirectory: false)
        // Шаг 1: в папку сеанса под временным именем. Прежний файл не тронут.
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.moveItem(at: source, to: temporary)
        } catch {
            throw TransferError.cannotStore(String(describing: error))
        }
        // Шаг 2: на место.
        do {
            if manager.fileExists(atPath: destination.path) {
                _ = try manager.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: destination)
            }
        } catch {
            // Уборка не должна скрыть исходную ошибку, поэтому её ошибки не бросаются.
            do {
                try manager.moveItem(at: temporary, to: source)
            } catch {
                try? manager.removeItem(at: temporary)
            }
            throw TransferError.cannotStore(String(describing: error))
        }
        return destination
    }
}
