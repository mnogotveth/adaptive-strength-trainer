// Хранилище записей на iPhone: список папок сеансов, приём файлов с часов,
// архив для отправки на Mac.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import SwiftUI
import WatchConnectivity

/// Список записей для «Прогресса», «Истории» и «Сегодня» и владелец сеанса связи с часами.
///
/// Создаётся один раз при запуске приложения (в `TrainerPhoneApp`), а не при
/// открытии вкладки: файлы, которые система доставила, пока приложение не
/// работало, приходят сразу после активации `WCSession`, и к этому моменту
/// делегат уже должен быть назначен.
///
/// Сам ничего не разбирает: сводку папки строит `Recording.loadSessionOverview`,
/// полученный файл кладёт на место `Transfer.storeReceivedFile` (оба в
/// `Shared/`, проверены самотестом). Приём файлов: `iOS/Transfer/SessionReceiving.swift`.
@MainActor
final class RecordsStore: NSObject, ObservableObject {
    /// Записи, новые сверху.
    @Published private(set) var records: [Recording.SessionOverview] = []
    /// Ошибка приёма файла или активации связи с часами.
    @Published var problem: String?
    /// Что стало с заданием для часов (`iOS/Transfer/AssignmentSending.swift`).
    @Published private(set) var assignmentDelivery = AssignmentDelivery.waiting
    /// Что передать и что уже передано: решения в `Shared/`, проверены самотестом.
    private var outbox = AssignmentOutbox()

    /// Папка записей на iPhone: Documents/Sessions. Папка Documents видна в
    /// приложении «Файлы» (UIFileSharingEnabled в Info.plist).
    nonisolated static var sessionsRoot: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Sessions", isDirectory: true)
    }

    override init() {
        super.init()
        if WCSession.isSupported() {
            // Делегат назначается до activate(): так требует WCSession.h.
            let session = WCSession.default
            session.delegate = self
            session.activate()
        } else {
            problem = "Связь с часами на этом устройстве недоступна"
        }
        reload()
    }

    #if DEBUG
    /// Демонстрационный режим: записи в памяти, ни диска, ни связи с часами.
    private var isDemo = false

    init(demoRecords: [Recording.SessionOverview], delivery: AssignmentDelivery) {
        super.init()
        records = demoRecords
        isDemo = true
        assignmentDelivery = delivery
    }
    #endif

    /// Перечитать список с диска. Читаются meta.json, sets.csv, events.csv и отметка
    /// об удалённом движении (килобайты), поэтому можно на главном потоке.
    func reload() {
        #if DEBUG
        if isDemo { return }
        #endif
        let root = Self.sessionsRoot
        records = Recording.sessionFolderNames(in: root).reversed().map { name in
            Recording.loadSessionOverview(folder: root.appendingPathComponent(name, isDirectory: true))
        }
    }

    func record(named folderName: String) -> Recording.SessionOverview? {
        records.first { $0.folderName == folderName }
    }

    nonisolated static func folderURL(_ folderName: String) -> URL {
        sessionsRoot.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Удалить запись с iPhone. Повторно с часов она не придёт: часы уже отметили её
    /// доставленной или узнают о приёме из прошлого подтверждения, где она остаётся и
    /// после удаления (`Transfer.mergedReceipts`).
    ///
    /// Подтверждение значит «iPhone это получил», а не «запись сейчас лежит на iPhone».
    /// Поэтому часы удалят и свою копию, когда запись перестанет быть одной из трёх
    /// последних (`Transfer.cleanUp`). Дальше она есть только на Mac, если её туда отправили.
    func delete(folderName: String) {
        // Имя берётся из списка папок, но в путь без проверки не подставляется.
        guard Transfer.isSafeName(folderName) else { return }
        #if DEBUG
        if isDemo {
            records.removeAll { $0.folderName == folderName }
            return
        }
        #endif
        do {
            try FileManager.default.removeItem(at: Self.folderURL(folderName))
        } catch {
            problem = "Запись не удалена: \(error.localizedDescription)"
        }
        reload()
    }

    /// Удалить motion.csv у записей, которые подтвердил человек. Остальные файлы остаются,
    /// и рядом с ними отметка (`Shared/Recording/RecordingStorage.swift`): запись не станет
    /// неполной, а часы не пришлют файл снова.
    func removeMotion(from folderNames: Set<String>) {
        #if DEBUG
        if isDemo { return }
        #endif
        let result = Recording.removeMotion(from: folderNames, sessionsRoot: Self.sessionsRoot, now: Date())
        if let failure = result.failure {
            problem = "Место освобождено не полностью: \(failure)"
        }
        reload()
    }

    enum ArchiveError: Error {
        /// Система не отдала архив и не сообщила об ошибке.
        case notProduced
    }

    /// Один zip-архив папки сеанса для отправки на Mac.
    ///
    /// `NSFileCoordinator` с `.forUploading` для папки отдаёт временный zip с
    /// её содержимым; после блока система его удаляет, поэтому файл
    /// копируется внутри блока. Не подтверждено без устройства: лежит ли в
    /// архиве сама папка или только её файлы.
    ///
    /// Вызывается не с главного потока: для часа записи это десятки мегабайт.
    nonisolated static func makeArchive(of folder: URL) throws -> URL {
        let manager = FileManager.default
        let destination = manager.temporaryDirectory.appendingPathComponent(folder.lastPathComponent + ".zip")
        var coordinationError: NSError?
        var copied: Result<Void, Error> = .failure(ArchiveError.notProduced)
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading,
                                       error: &coordinationError) { archive in
            copied = Result {
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.copyItem(at: archive, to: destination)
            }
        }
        if let coordinationError {
            throw coordinationError
        }
        try copied.get()
        return destination
    }

    // MARK: - Вызывается из делегата WCSession на главном потоке

    func fileReceived(errorText: String?) {
        if let errorText {
            problem = errorText
        }
        reload()
        sendReceipts()
    }

    func activationFinished(errorText: String?) {
        if let errorText {
            problem = "Связь с часами: \(errorText)"
        }
        watchStateChanged()
    }

    // MARK: - Задание на часы

    /// Запомнить задание и передать, если связь уже есть.
    func sendToWatch(_ assignment: DayAssignment) {
        #if DEBUG
        if isDemo { return }
        #endif
        outbox.pending = assignment
        sendPendingAssignment()
    }

    /// Другие часы, приложение на них поставили или удалили: нынешнему может быть нужно
    /// задание, даже если прежнее его уже получило.
    func watchStateChanged() {
        outbox.watchChanged()
        sendPendingAssignment()
        sendReceipts()
    }

    /// Сказать часам, какие файлы записей уже здесь. Связь не готова: ждём следующего
    /// случая, при каждом запуске список всё равно собирается заново. Поэтому доходит
    /// подтверждение и для записей, принятых до появления этого кода.
    private func sendReceipts() {
        #if DEBUG
        if isDemo { return }
        #endif
        guard WatchLink.current == .ready else { return }
        let session = WCSession.default
        // Основа читается и заменяется на главном потоке, как и при отправке задания:
        // между чтением и записью никто не вклинится.
        let current = session.applicationContext
        let onDisk = Recording.addingRemovedMotion(to: Transfer.receiptsOnDisk(sessionsRoot: Self.sessionsRoot),
                                                   sessionsRoot: Self.sessionsRoot)
        let receipts = Transfer.mergedReceipts(previous: Transfer.parseReceipts(current) ?? [:], onDisk: onDisk)
        do {
            try session.updateApplicationContext(
                Transfer.context(current, replacingReceipts: receipts, sentAt: Date()))
        } catch {
            problem = "Подтверждение для часов не передано: \(error.localizedDescription)"
        }
    }

    private func sendPendingAssignment() {
        switch outbox.nextStep(link: .current, calendar: .current) {
        case .wait: assignmentDelivery = .waiting
        case .refuse(let reason): assignmentDelivery = .failed(reason)
        case .alreadySent: assignmentDelivery = .queued
        case .send(let assignment):
            assignmentDelivery = AssignmentDelivery.send(assignment)
            if assignmentDelivery == .queued { outbox.markSent(assignment) }
        }
    }
}
