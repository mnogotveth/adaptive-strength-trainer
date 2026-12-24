// Связь с iPhone через WatchConnectivity: отправка записей, приём подтверждений и задания на день.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import SwiftUI
import WatchConnectivity

/// Ставит файлы закрытых сеансов в очередь системы и помнит, что доставлено.
///
/// Сам ничего не решает: что отправлять, считает `Transfer.inspectFolder` и
/// `Transfer.sendPlan`, что удалять, `Transfer.cleanUp` из `Shared/` (они проверены
/// самотестом). Здесь только край: спросить у `WCSession`, что уже в очереди, вызвать
/// `transferFile` и записать отметку о доставке.
///
/// О доставке часы узнают двумя путями: система сообщает о конце передачи (didFinish)
/// и iPhone присылает список принятых файлов с размерами (`Transfer.applyReceipts`).
/// На первой проверке на устройствах отметки по didFinish не появились, причина не
/// установлена, поэтому одного этого пути мало.
///
/// Запись удаляется с часов, только когда iPhone подтвердил все её файлы; отметки по
/// didFinish для этого мало. Последние записи остаются всегда. Оборванные сеансы (папка
/// без meta.json) не отправляются и не удаляются.
///
/// Задание на день принимает тоже он: делегат у `WCSession` один. Само задание уходит
/// в `AssignmentStore`.
///
/// Потоки. Всё состояние на главном потоке. Методы делегата `WCSession`
/// приходят на фоновой очереди, поэтому они `nonisolated`: достают из
/// аргументов значения и уходят на главный поток через `DispatchQueue.main`.
@MainActor
final class SessionSender: NSObject, ObservableObject {
    /// План по каждой закрытой папке сеанса: по нему экран пишет статус.
    @Published private(set) var plans: [String: Transfer.SendPlan] = [:]
    /// Закрытые сеансы, которые ещё не доставлены целиком.
    @Published private(set) var pendingCount = 0
    /// Папки без meta.json: оборванные сбоем (или сеанс, который идёт сейчас).
    @Published private(set) var unclosedCount = 0
    /// Сеанс связи с iPhone активирован, и подтверждение, лежавшее к этому моменту,
    /// учтено: до этого ставить в очередь нельзя.
    @Published private(set) var isActivated = false
    /// Последняя ошибка отправки; сбрасывается первой же успешной доставкой.
    @Published private(set) var lastError: String?
    /// Закрытая запись, у которой meta.json не разобрался (по последнему просмотру).
    @Published private(set) var unreadableNote: String?
    /// Почему не удалось убрать старые записи (по последней уборке).
    @Published private(set) var cleanupNote: String?

    /// Файлы, поставленные в очередь в этом запуске. Нужно на случай, если
    /// новая передача не сразу видна в `outstandingFileTransfers` (не
    /// подтверждено): иначе motion.csv мог бы уйти дважды.
    private var queuedThisRun: Set<Transfer.FileTag> = []

    /// Обработчик активации дошёл до главного потока, то есть уже полученное подтверждение
    /// от iPhone применено. Одного `activationState` мало: оно меняется на фоновой очереди
    /// раньше, а `sendPending()` зовут и экраны при появлении. В этот промежуток часы
    /// успевали поставить в очередь файлы, которые iPhone уже подтвердил.
    private var activationHandled = false

    /// Счётчики для разбора сбоя с отметками, на работу не влияют.
    private var stats = Transfer.FinishStats()
    private static var statsURL: URL { AssignmentStore.defaultFolder.appendingPathComponent("transfer_stats.json") }

    private let assignments: AssignmentStore
    /// Тренировка не идёт и не запускается. Обязательный параметр: забытое условие
    /// разрешило бы удаление посреди тренировки.
    private let canCleanUp: @MainActor () -> Bool

    init(assignments: AssignmentStore, canCleanUp: @escaping @MainActor () -> Bool) {
        self.assignments = assignments
        self.canCleanUp = canCleanUp
        super.init()
        if let data = try? Data(contentsOf: Self.statsURL),
           let saved = try? JSONDecoder().decode(Transfer.FinishStats.self, from: data) {
            stats = saved
        }
        // Делегат назначается до activate(): так требует WCSession.h.
        let session = WCSession.default
        session.delegate = self
        session.activate()
        refresh(enqueue: false)
    }

    #if DEBUG
    /// Демонстрационный режим: ни связи, ни диска.
    private var isDemo = false

    init(demoPlans: [String: Transfer.SendPlan], assignments: AssignmentStore) {
        self.assignments = assignments
        canCleanUp = { false }
        super.init()
        isDemo = true
        isActivated = true
        plans = demoPlans
        pendingCount = demoPlans.values.filter { $0.status != .delivered }.count
    }
    #endif

    /// Просмотреть записи и поставить в очередь всё, что ещё не доставлено и
    /// не стоит в очереди. Можно звать сколько угодно раз: в одном запуске
    /// приложения дублей не будет. После перезапуска файл может уйти второй
    /// раз, только если о его доставке не сообщила система и ещё не дошло
    /// подтверждение от iPhone. Повтор безвреден: iPhone заменит файл тем же
    /// содержимым и подтвердит снова.
    func sendPending() {
        refresh(enqueue: true)
    }

    private func refresh(enqueue: Bool) {
        #if DEBUG
        if isDemo { return }
        #endif
        let session = WCSession.default
        let active = activationHandled && session.activationState == .activated
        isActivated = active

        var inFlight = queuedThisRun
        if active {
            for transfer in session.outstandingFileTransfers {
                // Передача с неразборчивой подписью не наша: пропускается.
                if let tag = try? Transfer.parseMetadata(transfer.file.metadata) {
                    inFlight.insert(tag)
                }
            }
        }

        let root = RecordingPipeline.sessionsRoot
        // До просмотра папок: удалённая запись не должна попасть в планы и в очередь.
        if active, canCleanUp() {
            // Подтверждения нет: удалять нечего, но остаток прошлой уборки дочищается.
            let receipts = Transfer.parseReceipts(session.receivedApplicationContext) ?? [:]
            let result = Transfer.cleanUp(sessionsRoot: root, receipts: receipts, inFlight: inFlight)
            cleanupNote = result.failure.map { "Старые записи не удалены: \($0)" }
        }

        var newPlans: [String: Transfer.SendPlan] = [:]
        var pending = 0
        var unclosed = 0
        var unreadable: String?
        for name in Recording.sessionFolderNames(in: root) {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let queuedNames = Set(inFlight.filter { $0.folderName == name }.map(\.fileName))
            switch Transfer.inspectFolder(folder, inFlight: queuedNames) {
            case .unclosed:
                unclosed += 1
            case .unreadableMeta(let text):
                // Бывает один раз, если папку просмотрели, пока регистратор
                // писал meta.json; следующий просмотр прочитает её верно.
                pending += 1
                unreadable = "Запись \(name) не читается: \(text)"
            case .closed(var plan):
                if enqueue, active, !plan.toSend.isEmpty {
                    for fileName in plan.toSend {
                        let tag = Transfer.FileTag(folderName: name, fileName: fileName)
                        session.transferFile(folder.appendingPathComponent(fileName),
                                             metadata: Transfer.metadata(for: tag))
                        queuedThisRun.insert(tag)
                    }
                    // Для экрана план пересчитывается: поставленное теперь в очереди.
                    plan.inFlight += plan.toSend
                    plan.toSend = []
                }
                if plan.status != .delivered {
                    pending += 1
                }
                newPlans[name] = plan
            }
        }
        plans = newPlans
        pendingCount = pending
        unclosedCount = unclosed
        unreadableNote = unreadable
    }

    /// Система закончила передачу файла (вызывается на главном потоке).
    /// - Parameter unsignedReason: почему не разобралась подпись, если tag равен nil.
    private func transferFinished(tag: Transfer.FileTag?, unsignedReason: String?, errorText: String?) {
        if let tag { queuedThisRun.remove(tag) }
        let outcome = Transfer.finishOutcome(tag: tag, errorText: errorText)
        stats.add(outcome, unsignedReason: unsignedReason)
        saveStats()
        // Запись уже удалена: iPhone её получил, а сообщение системы опоздало. Отмечать
        // негде, и ошибка на экране говорила бы о том, чего больше нет.
        if let tag, !Transfer.sessionFolderExists(tag.folderName, in: RecordingPipeline.sessionsRoot) {
            refresh(enqueue: false)
            return
        }
        switch outcome {
        case .delivered(let tag):
            do {
                let folder = RecordingPipeline.sessionsRoot.appendingPathComponent(tag.folderName, isDirectory: true)
                try Transfer.markDelivered(fileName: tag.fileName, in: folder)
                lastError = nil
            } catch {
                lastError = "Отметка о доставке не записана: \(error.localizedDescription)"
            }
        case .failed(let tag, let text):
            lastError = "\(tag?.fileName ?? "Файл") не отправлен: \(text)"
        case .unsigned:
            // Какой файл отметить, неизвестно, а угадывать нельзя: ошибочная отметка
            // оставила бы запись без отправки.
            lastError = "Файл передан, но система не назвала какой. Ждём подтверждения от iPhone"
        }
        // Без постановки в очередь: сразу после ошибки файл заново не
        // ставится, иначе при постоянной ошибке получился бы бесконечный
        // цикл. Он уйдёт при следующем вызове sendPending().
        refresh(enqueue: false)
        // Сообщение могло прийти позже подтверждения от iPhone: ждать тогда уже нечего.
        if pendingCount == 0 { lastError = nil }
    }

    /// iPhone прислал список принятых файлов. nil: списка в словаре нет.
    private func receiptsArrived(_ receipts: Transfer.Receipts?) {
        guard let receipts else { return }
        let (confirmed, failure) = Transfer.applyReceipts(receipts, sessionsRoot: RecordingPipeline.sessionsRoot)
        if !confirmed.isEmpty {
            queuedThisRun.subtract(confirmed)
            lastError = nil
            stats.confirmedByPhone += confirmed.count
            saveStats()
        }
        if let failure {
            lastError = "Отметка о доставке не записана: \(failure)"
        }
        refresh(enqueue: false)
    }

    private func saveStats() {
        // Счётчики только для разбора: ошибка записи отправке не мешает.
        try? FileManager.default.createDirectory(at: AssignmentStore.defaultFolder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(stats).write(to: Self.statsURL, options: .atomic)
    }

    private func activationFinished(errorText: String?) {
        if let errorText {
            lastError = "Связь с iPhone: \(errorText)"
        }
        // Ранние вызовы sendPending() с экранов ничего не поставили: этот делает всё за них.
        activationHandled = true
        sendPending()
    }

    // MARK: - Тексты для экранов

    /// Строки о передаче записи для экрана итога. Сами тексты и выбор ветки
    /// в `Transfer.statusLines` (Shared, проверено самотестом): здесь только
    /// подставляется состояние.
    func statusLines(forFolder folderName: String) -> [String] {
        Transfer.statusLines(plan: plans[folderName], isActivated: isActivated, lastError: lastError)
    }

    /// Доля переданных файлов для полоски; nil, если передача сейчас не идёт: полоска,
    /// которая никогда не сдвинется, обещала бы лишнее.
    func sentShare(forFolder folderName: String) -> Double? {
        guard isActivated, let plan = plans[folderName], !plan.inFlight.isEmpty,
              case .inProgress(let delivered, let total, _) = plan.status, total > 0 else { return nil }
        return Double(delivered) / Double(total)
    }
}

// MARK: - Делегат WCSession

extension SessionSender: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let errorText = error?.localizedDescription
        DispatchQueue.main.async {
            // Задание и подтверждение могли прийти, пока приложение не работало: последнее
            // принятое лежит здесь. Читаем уже на главном потоке, а не в методе делегата:
            // при запуске главный поток занят, и за это время мог прийти словарь новее.
            let context = WCSession.default.receivedApplicationContext
            self.assignments.receive(Transfer.parseAssignmentContext(context))
            // До activationFinished: она разрешает постановку в очередь, а подтверждённые
            // файлы ставить не нужно.
            self.receiptsArrived(Transfer.parseReceipts(context))
            self.activationFinished(errorText: errorText)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        // Разбор здесь: словарь [String: Any] на другой поток передавать нельзя.
        let received = Transfer.parseAssignmentContext(applicationContext)
        let receipts = Transfer.parseReceipts(applicationContext)
        DispatchQueue.main.async {
            self.assignments.receive(received)
            self.receiptsArrived(receipts)
        }
    }

    nonisolated func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        // Значения достаются здесь: объект передачи на главный поток не уходит.
        let tag: Transfer.FileTag?
        let unsignedReason: String?
        do {
            tag = try Transfer.parseMetadata(fileTransfer.file.metadata)
            unsignedReason = nil
        } catch {
            tag = nil
            unsignedReason = String(describing: error)
        }
        let errorText = error?.localizedDescription
        DispatchQueue.main.async {
            self.transferFinished(tag: tag, unsignedReason: unsignedReason, errorText: errorText)
        }
    }

    // На watchOS этих двух методов нет, на iOS они обязательны. Код часов
    // проверяется на типы через Mac Catalyst (там действуют правила iOS),
    // поэтому они есть только внутри условия; в настоящей сборке для часов
    // блок выбрасывается (docs/research/typecheck-without-xcode.md, раздел 4).
    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {}
    #endif
}
