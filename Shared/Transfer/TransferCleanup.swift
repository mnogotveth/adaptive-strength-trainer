import Foundation

// Удаление записей с часов.
//
// Удалить нельзя «почти правильно»: копия на часах может оказаться единственной. Поэтому
// решение здесь, а не в коде часов, и любое сомнение значит «оставить».
//
// Решает само подтверждение от iPhone, а не отметки transfer_state.json: отметку ставит и
// система (didFinish), а она не знает, сохранил ли iPhone файл и с каким размером.

extension Transfer {
    /// Сколько последних закрытых записей всегда остаётся на часах. Не параметр функций:
    /// случайный 0 стёр бы запасные копии.
    static let keptSessions = 3

    /// Папка рядом с Sessions, куда запись уходит перед удалением. Не внутри: просмотр
    /// записей принял бы её за сеанс.
    static let trashFolderName = "SessionsTrash"

    /// Закрытая запись, прочитанная с диска часов.
    struct StoredSession: Equatable, Sendable {
        var folderName: String
        var meta: Recording.Meta
        /// Обычные файлы папки: имя и размер в байтах.
        var files: [String: Int]
        /// Есть подпапка, ссылка или что-то ещё, кроме обычных файлов.
        var hasOtherItems: Bool
    }

    // MARK: - Решение

    /// Можно ли убирать записи сейчас.
    ///
    /// Строже, чем `canStartSending`: в фазе `finished` экран итога ещё показывает текущую
    /// запись, а при запуске тренировки её папка вот-вот появится.
    static func canCleanUp(during phase: WatchFlow.Phase, isStarting: Bool) -> Bool {
        phase == .notStarted && !isStarting
    }

    /// iPhone получил запись целиком, и в папке нет ничего, о чём он не знает.
    ///
    /// Полнота считается по диску, а не только по meta.files: файл сломавшегося канала
    /// в meta.json не попадает, на iPhone не уходит и есть только на часах.
    static func isFullyReceived(_ session: StoredSession, received: [String: Int]) -> Bool {
        let needed = Set(session.meta.files.map(\.name)).union([Recording.FileName.meta])
        let onDisk = session.files.filter { $0.key != stateFileName }
        return !session.hasOtherItems
            && Set(onDisk.keys) == needed
            && confirmedFiles(meta: session.meta, metaBytes: onDisk[Recording.FileName.meta],
                              received: received) == needed
            && onDisk.allSatisfy { received[$0.key] == $0.value }
    }

    /// Имена папок, которые можно удалить, от старых к новым.
    ///
    /// Последние записи определяет время начала, а не имя: в имени местное время, и после
    /// смены часового пояса порядок имён может разойтись с порядком тренировок.
    ///
    /// - Parameter inFlight: файлы в очереди системы. Папка с таким файлом остаётся: что
    ///   сделает система, если файл исчезнет, в документации не сказано.
    static func foldersToDelete(_ sessions: [StoredSession], receipts: Receipts,
                                inFlight: Set<FileTag>) -> [String] {
        let queued = Set(inFlight.map(\.folderName))
        return sessions
            .sorted { ($0.meta.startAnchor.unixTimeS, $0.folderName) < ($1.meta.startAnchor.unixTimeS, $1.folderName) }
            .dropLast(keptSessions)
            .filter { !queued.contains($0.folderName)
                && isFullyReceived($0, received: receipts[$0.folderName] ?? [:]) }
            .map(\.folderName)
    }

    // MARK: - Диск

    /// Имя безопасно, и это настоящая папка, а не ссылка.
    static func sessionFolderExists(_ folderName: String, in sessionsRoot: URL) -> Bool {
        guard isSafeName(folderName) else { return false }
        let folder = sessionsRoot.appendingPathComponent(folderName, isDirectory: true)
        return (try? itemType(folder)) == .typeDirectory
    }

    /// nil: не настоящая папка, нет meta.json, он не читается или говорит о другой папке.
    /// Такие папки не удаляются и в счёт последних записей не идут: иначе три обрывка
    /// вытеснили бы запасные копии настоящих тренировок.
    static func loadStoredSession(_ folderName: String, in sessionsRoot: URL) -> StoredSession? {
        guard sessionFolderExists(folderName, in: sessionsRoot) else { return nil }
        let folder = sessionsRoot.appendingPathComponent(folderName, isDirectory: true)
        let files = Recording.regularFiles(in: folder)
        guard files[Recording.FileName.meta] != nil,
              let data = try? Data(contentsOf: folder.appendingPathComponent(Recording.FileName.meta)),
              let meta = try? Recording.decodeMeta(data), meta.folderName == folderName else { return nil }
        let itemCount = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count
        // Содержимое не прочиталось: nil не равен числу, папка считается непонятной.
        return StoredSession(folderName: folderName, meta: meta, files: files,
                             hasOtherItems: itemCount != files.count)
    }

    struct CleanupResult: Equatable, Sendable {
        /// Папки, которых больше нет в Sessions.
        var deleted: [String] = []
        /// Текст первой ошибки.
        var failure: String?
    }

    /// Удаляет с часов записи, которые iPhone получил целиком, кроме последних.
    ///
    /// `removeItem` стирает файлы по одному, и остановка посередине оставила бы папку,
    /// похожую на оборванную или недосланную запись. Поэтому запись сначала целиком
    /// переносится в `SessionsTrash` (том один, это переименование) и стирается уже там.
    /// Остаток прошлой уборки стирается, даже если удалять нечего.
    static func cleanUp(sessionsRoot: URL, receipts: Receipts, inFlight: Set<FileTag>) -> CleanupResult {
        let manager = FileManager.default
        let trash = sessionsRoot.deletingLastPathComponent()
            .appendingPathComponent(trashFolderName, isDirectory: true)
        var result = CleanupResult()
        // Сбой с одной папкой не мешает остальным.
        func attempt(_ action: () throws -> Void) {
            do { try action() } catch { result.failure = result.failure ?? error.localizedDescription }
        }
        func emptyTrash() throws {
            for name in try manager.contentsOfDirectory(atPath: trash.path) {
                attempt { try manager.removeItem(at: trash.appendingPathComponent(name)) }
            }
        }

        do {
            // Обе проверки до первого изменения на диске.
            let hasSessions = try isRealFolder(sessionsRoot)
            var hasTrash = try isRealFolder(trash)
            if hasTrash { try emptyTrash() }
            guard hasSessions else { return result }

            let sessions = Recording.sessionFolderNames(in: sessionsRoot)
                .compactMap { loadStoredSession($0, in: sessionsRoot) }
            for name in foldersToDelete(sessions, receipts: receipts, inFlight: inFlight) {
                if !hasTrash {
                    try manager.createDirectory(at: trash, withIntermediateDirectories: false)
                    hasTrash = true
                }
                attempt {
                    // Новое имя: одноимённый неудалённый остаток помешал бы переносу.
                    try manager.moveItem(at: sessionsRoot.appendingPathComponent(name, isDirectory: true),
                                         to: trash.appendingPathComponent(UUID().uuidString, isDirectory: true))
                    result.deleted.append(name)
                }
            }
            if !result.deleted.isEmpty { try emptyTrash() }
        } catch {
            result.failure = result.failure ?? error.localizedDescription
        }
        return result
    }

    // MARK: - Внутреннее

    /// Тип самого элемента: `attributesOfItem`, в отличие от `fileExists`, не идёт по
    /// ссылке. nil: такого пути нет.
    private static func itemType(_ url: URL) throws -> FileAttributeType? {
        do {
            return try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return nil
        }
    }

    /// false: папки нет. Ссылка или файл на её месте это ошибка: очистка по ссылке стёрла
    /// бы чужое содержимое.
    private static func isRealFolder(_ url: URL) throws -> Bool {
        guard let type = try itemType(url) else { return false }
        guard type == .typeDirectory else { throw CleanupError.notAFolder(url.lastPathComponent) }
        return true
    }

    private enum CleanupError: LocalizedError {
        case notAFolder(String)

        var errorDescription: String? {
            switch self {
            case .notAFolder(let name): "\(name) это не папка"
            }
        }
    }
}
