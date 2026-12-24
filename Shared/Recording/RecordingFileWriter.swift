import Foundation

extension Recording {
    enum WriterError: Error, Equatable {
        /// Файл уже есть: данные исследования никогда не затираются молча.
        case fileAlreadyExists(path: String)
        /// Файл не создался, например нет папки (её создаёт код сеанса).
        case cannotCreateFile(path: String)
        /// Вызов после `close()`.
        case closed
    }

    /// Буферизованный построчный писатель одного CSV-файла.
    ///
    /// Копит строки в памяти и сбрасывает на диск пачками по `flushEveryRows`
    /// строк (и по явному `flush()`), считает строки и байты для meta.json.
    /// Рекомендуется 100 для motion.csv (сброс раз в секунду, около 8 КБ; при
    /// падении приложения теряется не больше секунды движения) и 1 для
    /// остальных файлов (строки редкие и ценные).
    ///
    /// Потоки. Писатель не потокобезопасный: у него один владелец, который
    /// вызывает его из одного потока или последовательной очереди. Класс не
    /// Sendable, но компилятор ловит нарушение этого правила не везде (опыт на
    /// Swift 6.1, docs/defense/recording-format.md, раздел 3):
    /// - передача в Task или actor: ошибка в режиме Swift 6 (самотест), но
    ///   только предупреждение в приложениях (Swift 5 с
    ///   SWIFT_STRICT_CONCURRENCY = complete, project.yml);
    /// - захват в DispatchQueue.async, Thread, OperationQueue.addOperation:
    ///   предупреждение в обоих режимах;
    /// - обработчик Core Motion: тип CMDeviceMotionHandler объявлен без
    ///   NS_SWIFT_SENDABLE, и компилятор не проверяет его вовсе.
    /// Поэтому для замеров движения правило обеспечивает код часов (следующий
    /// шаг): обработчик на OperationQueue с maxConcurrentOperationCount = 1, и
    /// писатель трогает только он.
    ///
    /// Сам писатель не actor: каждый замер стал бы асинхронным вызовом, а
    /// задачи, отправленные в actor из обработчика, не обязаны выполняться в
    /// порядке отправки, строки могли бы перемешаться.
    final class CSVFileWriter<R: Row> {
        let url: URL
        let flushEveryRows: Int
        /// Принятые строки данных (без заголовка), сброшенные и нет.
        private(set) var rowCount = 0
        /// Строки, которые нельзя записать честно (`csvFields()` вернул nil).
        private(set) var skippedRowCount = 0
        /// Байты заголовка и всех принятых строк, сброшенных и нет.
        /// После `close()` равен размеру файла на диске, если не было ошибки
        /// записи (см. `flush()`).
        private(set) var byteCount = 0

        /// nil после `close()`.
        private var handle: FileHandle?
        private var buffer = Data()
        private var bufferedRows = 0

        /// Создаёт файл и сразу пишет заголовок, чтобы файл был корректным CSV
        /// с первой секунды.
        init(url: URL, flushEveryRows: Int = 100) throws {
            precondition(flushEveryRows >= 1, "Сбрасывать буфер нужно хотя бы раз в одну строку")
            self.url = url
            self.flushEveryRows = flushEveryRows
            let path = url.path
            guard !FileManager.default.fileExists(atPath: path) else {
                throw WriterError.fileAlreadyExists(path: path)
            }
            let header = Data(Recording.csvLine(R.header).utf8)
            do {
                // withoutOverwriting: даже если файл появится между проверкой
                // выше и этой строкой, он не будет перезаписан.
                try header.write(to: url, options: .withoutOverwriting)
                let handle = try FileHandle(forWritingTo: url)
                // FileHandle открывается на начале файла, а заголовок уже там.
                _ = try handle.seekToEnd()
                self.handle = handle
            } catch {
                throw WriterError.cannotCreateFile(path: path)
            }
            byteCount = header.count
        }

        /// Добавить строку. Строка, которую нельзя записать честно, не пишется,
        /// а увеличивает `skippedRowCount` (он попадает в meta.json).
        func append(_ row: R) throws {
            guard handle != nil else { throw WriterError.closed }
            guard let fields = row.csvFields() else {
                skippedRowCount += 1
                return
            }
            let line = Recording.csvLine(fields).utf8
            buffer.append(contentsOf: line)
            byteCount += line.count
            rowCount += 1
            bufferedRows += 1
            if bufferedRows >= flushEveryRows {
                try flush()
            }
        }

        /// Записать буфер на диск. Код часов вызывает его ещё в конце подхода
        /// и при уходе приложения в фон.
        ///
        /// Ошибка записи (например, кончилось место) портит файл: после неё
        /// писатель больше не использовать, а записать событие error. Причина:
        /// `write(contentsOf:)` может успеть записать часть буфера и только
        /// потом бросить ошибку, а сколько байт ушло, он не сообщает. Буфер
        /// остаётся целиком, и следующий сброс (в том числе из `close()` и
        /// `deinit`) запишет это начало второй раз. Тогда размер на диске
        /// разойдётся с `byteCount`, и проверка полноты на iPhone покажет
        /// «размер не совпал». А если продолжать писать, буфер растёт без
        /// ограничения, пока ошибка не пройдёт.
        func flush() throws {
            guard let handle else { throw WriterError.closed }
            guard !buffer.isEmpty else { return }
            try handle.write(contentsOf: buffer)
            buffer.removeAll(keepingCapacity: true)
            bufferedRows = 0
        }

        /// Сбросить буфер, закрыть файл и вернуть описание файла для meta.json.
        func close() throws -> FileInfo {
            guard let handle else { throw WriterError.closed }
            try flush()
            try handle.close()
            self.handle = nil
            return FileInfo(name: url.lastPathComponent, bytes: byteCount,
                            rows: rowCount, skippedRows: skippedRowCount)
        }

        /// Страховка, если писатель забыли закрыть: попытаться сбросить буфер
        /// и закрыть файл, ошибки игнорируются. Полагаться на неё нельзя:
        /// meta.json без `close()` не получит описания файла.
        deinit {
            guard let handle else { return }
            if !buffer.isEmpty {
                try? handle.write(contentsOf: buffer)
            }
            try? handle.close()
        }
    }
}

/// Явная пометка «не Sendable»: намерение видно в коде, а там, где требуется
/// Sendable, компилятор пишет «conformance ... is unavailable». Защиты сверх
/// этого она не даёт: класс и без неё не Sendable (Swift не выводит Sendable
/// для классов), а `extension ...: @unchecked Sendable {}` в другом файле того
/// же модуля собирается без замечаний и снимает все проверки (опыт на
/// Swift 6.1). Такой extension в проекте писать нельзя.
@available(*, unavailable)
extension Recording.CSVFileWriter: Sendable {}
