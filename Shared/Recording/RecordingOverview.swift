import Foundation

// Сводка сеанса для списка записей на iPhone.
//
// Экран «Записи» показывает каждую папку сеанса одной строкой: когда, сколько
// длилась, сколько подходов, дошла ли целиком. Всё это собирается здесь из
// meta.json, sets.csv, events.csv и списка файлов папки, а экран только рисует. Так
// сводку можно проверить самотестом на файлах, которые записал регистратор.

extension Recording {
    struct SessionOverview: Equatable, Sendable {
        enum State: Equatable, Sendable {
            /// Все файлы из meta.json на месте, размеры совпали. Файл движения, который человек
            /// удалил сам, тоже считается пришедшим (`removedMotionBytes`).
            case complete
            /// meta.json есть, но чего-то не хватает или размер не совпал.
            case incomplete
            /// meta.json ещё не пришёл: проверять полноту нечем.
            case waitingForMeta
            /// meta.json пришёл, но не разобрался; внутри текст ошибки.
            case unreadableMeta(String)
        }

        var folderName: String
        var state: State
        /// nil, если meta.json нет или он не читается.
        var completeness: CompletenessReport?
        var startDate: Date?
        var timeZoneIdentifier: String?
        /// Конец минус начало по шкале uptime, с (как на экране итога часов);
        /// nil без end_anchor.
        var durationS: Double?
        var meanMotionRateHz: Double?
        var batteryStart: Double?
        var batteryEnd: Double?
        /// Строки sets.csv; nil, если файла нет или он не разобрался.
        var sets: [SetRow]?
        /// Коды упражнений без повторов, в порядке первого появления.
        var exercises: [String]
        /// Обычные файлы папки: имя и размер в байтах.
        var files: [String: Int]
        var totalBytes: Int
        /// Тексты ошибок разбора meta.json, sets.csv и events.csv.
        var problems: [String]
        /// Что было задано на подход, по номеру подхода, для упражнения из sets.csv. Пусто у свободной тренировки
        /// и если events.csv ещё не пришёл.
        var plans: [Int: SetPlan] = [:]
        /// Размер motion.csv, удалённого ради места; nil, если его не удаляли.
        var removedMotionBytes: Int?
    }

    /// Сводка по уже прочитанным данным (без диска: так её проще проверять).
    ///
    /// sets.csv разбирается независимо от meta.json: порядок доставки файлов
    /// не гарантирован, и число подходов полезно видеть ещё до meta.json.
    static func sessionOverview(folderName: String, metaData: Data?, setsData: Data?,
                                eventsData: Data? = nil, removedMotionData: Data? = nil,
                                files: [String: Int]) -> SessionOverview {
        var overview = SessionOverview(
            folderName: folderName, state: .waitingForMeta, completeness: nil,
            startDate: nil, timeZoneIdentifier: nil, durationS: nil, meanMotionRateHz: nil,
            batteryStart: nil, batteryEnd: nil, sets: nil, exercises: [],
            files: files, totalBytes: files.values.reduce(0, +), problems: [])
        // Отметка говорит только об отсутствующем файле: пришедший снова важнее её.
        if files[FileName.motion] == nil {
            overview.removedMotionBytes = decodeRemovedMotion(removedMotionData)?.motionBytes
        }

        if let metaData {
            do {
                let meta = try decodeMeta(metaData)
                // Полнота отвечает на вопрос «всё ли пришло», поэтому удалённое входит в неё,
                // а наша отметка нет: с часов она не приходила.
                var received = files
                received[removedMotionFileName] = nil
                if let bytes = overview.removedMotionBytes { received[FileName.motion] = bytes }
                let report = checkCompleteness(meta: meta, receivedFiles: received)
                overview.completeness = report
                overview.state = report.isComplete ? .complete : .incomplete
                overview.startDate = meta.startAnchor.date
                overview.timeZoneIdentifier = meta.timeZoneIdentifier
                // По шкале uptime, как на экране итога часов: дата реального
                // времени может прыгнуть (синхронизация часов), uptime нет.
                overview.durationS = meta.endAnchor.map { $0.systemUptimeS - meta.startAnchor.systemUptimeS }
                overview.meanMotionRateHz = meta.motionRate?.meanRateHz
                overview.batteryStart = meta.batteryStart
                overview.batteryEnd = meta.batteryEnd
            } catch {
                let text = "\(FileName.meta): \(error)"
                overview.state = .unreadableMeta(text)
                overview.problems.append(text)
            }
        }

        if let setsData {
            do {
                let rows = try parseCSV(SetRow.self, from: setsData)
                overview.sets = rows
                for row in rows where !overview.exercises.contains(row.exercise) {
                    overview.exercises.append(row.exercise)
                }
            } catch {
                overview.problems.append("\(FileName.sets): \(error)")
            }
        }
        if let eventsData {
            do {
                overview.plans = setPlans(in: try parseCSV(EventRow.self, from: eventsData), sets: overview.sets ?? [])
            } catch {
                overview.problems.append("\(FileName.events): \(error)")
            }
        }
        return overview
    }

    /// Читает папку сеанса и строит сводку. Не бросает: чего нет, того нет в
    /// сводке. Читаются только meta.json, sets.csv и events.csv (килобайты), большой
    /// motion.csv не открывается, берётся лишь его размер.
    static func loadSessionOverview(folder: URL) -> SessionOverview {
        let files = regularFiles(in: folder)
        func contents(_ name: String) -> Data? {
            guard files[name] != nil else { return nil }
            return try? Data(contentsOf: folder.appendingPathComponent(name))
        }
        return sessionOverview(folderName: folder.lastPathComponent,
                               metaData: contents(FileName.meta),
                               setsData: contents(FileName.sets),
                               eventsData: contents(FileName.events),
                               removedMotionData: contents(removedMotionFileName),
                               files: files)
    }

    /// Обычные файлы папки (без подпапок): имя и размер в байтах.
    static func regularFiles(in folder: URL) -> [String: Int] {
        let manager = FileManager.default
        var result: [String: Int] = [:]
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let path = folder.appendingPathComponent(name).path
            guard let attributes = try? manager.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.intValue else { continue }
            result[name] = size
        }
        return result
    }

    /// Имена подпапок `root` по возрастанию. Имя папки сеанса начинается с
    /// даты и времени, поэтому это порядок от старых к новым. Файлы
    /// пропускаются; если `root` нет, список пустой.
    static func sessionFolderNames(in root: URL) -> [String] {
        let manager = FileManager.default
        let names = (try? manager.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { name in
            var isDirectory: ObjCBool = false
            return manager.fileExists(atPath: root.appendingPathComponent(name).path,
                                      isDirectory: &isDirectory) && isDirectory.boolValue
        }.sorted()
    }

    /// Длительность для экрана: «м:сс» или «ч:мм:сс». Секунды округляются до
    /// целых (59,5 с это уже 1:00). NaN, бесконечность и отрицательное: «--».
    static func durationText(_ seconds: Double) -> String {
        // Верхняя граница защищает преобразование в Int от переполнения.
        guard seconds.isFinite, seconds >= 0, seconds < 1e12 else { return "--" }
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        func twoDigits(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0
            ? "\(hours):\(twoDigits(minutes)):\(twoDigits(rest))"
            : "\(minutes):\(twoDigits(rest))"
    }
}
