// Приём файлов записи с часов через WatchConnectivity.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import WatchConnectivity

// Методы делегата приходят на фоновой очереди WCSession, не на главной.
// Поэтому они `nonisolated`: работа с файлом делается прямо в них, а на
// главный поток уходит только текст ошибки и просьба перечитать список.

extension RecordsStore: WCSessionDelegate {
    /// Часы передали файл.
    ///
    /// Файл лежит во временной папке входящих, и система удалит его, как
    /// только этот метод вернётся (WCSession.h). Поэтому перенос на место
    /// выполняется здесь же и синхронно: никаких `Task`, `await` и перехода
    /// на другой поток до него.
    ///
    /// Порядок доставки не гарантирован: каждый файл несёт в metadata имя
    /// папки сеанса и своё имя, полноту потом считает список записей по
    /// meta.json.
    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        var errorText: String?
        do {
            let tag = try Transfer.parseMetadata(file.metadata)
            try Transfer.storeReceivedFile(at: file.fileURL, tag: tag, sessionsRoot: RecordsStore.sessionsRoot)
        } catch {
            // Файл не сохранён, но данные не потеряны: оригинал остался на часах.
            errorText = "Файл с часов не сохранён: " + Self.describe(error)
        }
        let text = errorText
        DispatchQueue.main.async {
            self.fileReceived(errorText: text)
        }
    }

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        let errorText = error?.localizedDescription
        DispatchQueue.main.async {
            self.activationFinished(errorText: errorText)
        }
    }

    /// Часы создали пару, приложение на них поставили или удалили.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.watchStateChanged()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        // Переключение на другие часы началось; делать нечего.
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        // Сеанс с прежними часами закрыт: для новых его нужно активировать снова.
        WCSession.default.activate()
    }

    /// Текст ошибки приёма по-русски.
    private nonisolated static func describe(_ error: Error) -> String {
        guard let error = error as? Transfer.TransferError else {
            return error.localizedDescription
        }
        switch error {
        case .missingMetadata:
            return "у файла нет подписи"
        case .missingKey(let key):
            return "в подписи нет поля \(key)"
        case .notAString(let key):
            return "поле \(key) в подписи не строка"
        case .unsafeName(let key, let value):
            return "недопустимое имя в поле \(key): «\(value)»"
        case .cannotStore(let text):
            return "ошибка записи на диск: \(text)"
        }
    }
}
