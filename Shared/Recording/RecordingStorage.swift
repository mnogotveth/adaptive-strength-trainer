import Foundation

// Освобождение места на iPhone.
//
// Почти весь объём записи это motion.csv (28,5 МБ за час), а «История» и «Прогресс» его
// не читают. Поэтому удалить можно только его: подходы, пульс и события остаются.
//
// Рядом с записью остаётся отметка с размером удалённого файла. Без неё запись выглядела бы
// неполной, а подтверждение для часов потеряло бы этот файл, и часы прислали бы его снова.

extension Recording {
    /// Отметка об удалённом motion.csv, лежит в папке записи на iPhone.
    static let removedMotionFileName = "motion_removed.json"

    /// Столько последних полных записей не трогаем. Число то же, что на часах
    /// (`Transfer.keptSessions`): свежая запись может быть ещё не отправлена на Mac.
    static let keptMotionSessions = 3

    struct RemovedMotion: Codable, Equatable, Sendable {
        /// Размер удалённого файла: им он входит в проверку полноты и в подтверждение для часов.
        var motionBytes: Int
        /// ISO 8601, для человека. Код не читает.
        var removedAt: String

        enum CodingKeys: String, CodingKey {
            case motionBytes = "motion_bytes"
            case removedAt = "removed_at"
        }
    }

    // MARK: - Решение без диска

    struct RemovableMotion: Equatable, Sendable {
        var folderName: String
        var bytes: Int
    }

    /// Записи, у которых можно удалить motion.csv, от старых к новым.
    ///
    /// Последние считаются среди полных: иначе три оборванные записи заняли бы их место,
    /// и движение осталось бы без запаса. Порядок по времени начала, а не по имени папки:
    /// в имени местное время, и смена пояса могла бы его перепутать.
    static func removableMotion(in records: [SessionOverview]) -> [RemovableMotion] {
        records
            .compactMap { record in record.state == .complete ? record.startDate.map { (record, $0) } : nil }
            .sorted { ($0.1, $0.0.folderName) < ($1.1, $1.0.folderName) }
            .dropLast(keptMotionSessions)
            .compactMap { record, _ in
                record.files[FileName.motion].map { RemovableMotion(folderName: record.folderName, bytes: $0) }
            }
    }

    // MARK: - Диск

    struct MotionRemoval: Equatable, Sendable {
        /// Записи, у которых motion.csv удалён.
        var removed: [RemovableMotion] = []
        /// Текст первой ошибки. Сбой с одной записью не мешает остальным.
        var failure: String?
    }

    /// Удаляет motion.csv у записей, которые подтвердил человек.
    ///
    /// Решение принимается ещё раз по диску: пока открыт вопрос, запись могли удалить, а с
    /// часов могла прийти новая. Удаляется пересечение, то есть никогда не больше подтверждённого.
    static func removeMotion(from folderNames: Set<String>, sessionsRoot: URL, now: Date) -> MotionRemoval {
        let records = sessionFolderNames(in: sessionsRoot).map {
            loadSessionOverview(folder: sessionsRoot.appendingPathComponent($0, isDirectory: true))
        }
        var result = MotionRemoval()
        for item in removableMotion(in: records) where folderNames.contains(item.folderName) {
            let folder = sessionsRoot.appendingPathComponent(item.folderName, isDirectory: true)
            let marker = folder.appendingPathComponent(removedMotionFileName)
            do {
                // Сначала отметка: остановка между шагами оставит файл и отметку, и файл важнее.
                // В обратном порядке запись осталась бы неполной навсегда.
                let content = RemovedMotion(motionBytes: item.bytes, removedAt: iso8601String(now, timeZone: .gmt))
                try JSONEncoder().encode(content).write(to: marker, options: .atomic)
                do {
                    try FileManager.default.removeItem(at: folder.appendingPathComponent(FileName.motion))
                } catch {
                    // Файл на месте, отметка была бы неправдой.
                    try? FileManager.default.removeItem(at: marker)
                    throw error
                }
                result.removed.append(item)
            } catch {
                result.failure = result.failure ?? error.localizedDescription
            }
        }
        return result
    }

    /// Дополняет подтверждение для часов удалёнными файлами: «iPhone это получил», хотя на
    /// диске файла уже нет. Прошлое подтверждение помнит то же самое, но оно может и не
    /// сохраниться, а отметка лежит вместе с записью. Сама отметка часам не нужна.
    static func addingRemovedMotion(to receipts: [String: [String: Int]],
                                    sessionsRoot: URL) -> [String: [String: Int]] {
        var result = receipts
        for (name, files) in receipts where files[removedMotionFileName] != nil {
            let marker = sessionsRoot.appendingPathComponent(name, isDirectory: true)
                .appendingPathComponent(removedMotionFileName)
            result[name]?[removedMotionFileName] = nil
            // Файл мог прийти с часов снова: тогда верен размер с диска.
            if files[FileName.motion] == nil, let removed = decodeRemovedMotion(try? Data(contentsOf: marker)) {
                result[name]?[FileName.motion] = removed.motionBytes
            }
        }
        return result
    }

    /// nil: отметки нет или она испорчена. Тогда запись честно неполная.
    static func decodeRemovedMotion(_ data: Data?) -> RemovedMotion? {
        guard let data, let value = try? JSONDecoder().decode(RemovedMotion.self, from: data),
              value.motionBytes >= 0 else { return nil }
        return value
    }
}
