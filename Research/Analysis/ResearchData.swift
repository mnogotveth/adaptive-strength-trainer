import Foundation

// Чтение записей с диска и отбор (постановка 122, п. 3.1). Записи только читаются.

/// Один подход с уже посчитанными признаками.
struct ResearchSet: Equatable, Sendable {
    enum Motion: Equatable, Sendable {
        /// motion.csv удалён кнопкой «Освободить место».
        case removed
        /// Движения нет, оно битое или у упражнения нет счётчика.
        case unavailable
        /// Пересчёт темпа текущим кодом. regularMarks: нет запасных и поздних отметок.
        case tempo(TempoAnalysis, regularMarks: Bool)
    }

    var row: Recording.SetRow
    var plan: Recording.SetPlan?
    var motion: Motion
    /// Подъём пульса в подходе, уд/мин; nil, если пульса не хватает.
    var pulseRise: Double?
}

struct ResearchSession: Equatable, Sendable {
    /// Путь папки от корня данных.
    var folder: String
    var sessionID: UUID
    var start: Date
    var timeZoneIdentifier: String
    var appVersion: String?
    /// events.csv цел: без него не узнать разминку, облегчённый день и готовность.
    var hasEvents: Bool
    var hasMotion: Bool
    var hasHeartRate: Bool
    var sets: [ResearchSet]
    var readiness: Recording.ReadinessStamp?
    /// Промежутки между соседними замерами пульса, с.
    var pulseGaps: [Double]

    var timeZone: TimeZone { TimeZone(identifier: timeZoneIdentifier) ?? .gmt }
    var day: Int { ExerciseProgress.dayNumber(start, in: timeZone) }
}

struct ResearchDataset: Equatable, Sendable {
    struct Excluded: Equatable, Sendable {
        var folder: String
        var reason: String
    }

    var sessions: [ResearchSession] = []
    /// Записи, исключённые целиком.
    var excluded: [Excluded] = []
    /// Найденные архивы: программа их не распаковывает.
    var archives: [String] = []
    /// Что не сработало в exclude.txt: иначе опечатка молча оставила бы пробную запись в расчёте.
    var excludeProblems: [String] = []
}

enum ResearchData {
    /// Наибольший промежуток без пульса, с: не больше двух пропущенных замеров подряд
    /// при обычных 5 с во время тренировки.
    static let maxPulseGap = 15.0

    /// Подъём пульса: наибольший в (tStart, tEnd] минус последний замер за 15 с до начала.
    /// Только по данным до конца подхода: позже человек уже ставит отметку.
    static func pulseRise(_ rates: [Recording.HeartRateRow], tStart: Double, tEnd: Double) -> Double? {
        let sorted = rates.filter { $0.t.isFinite && $0.bpm.isFinite }.sorted { $0.t < $1.t }
        guard let before = sorted.last(where: { $0.t >= tStart - maxPulseGap && $0.t <= tStart }) else { return nil }
        let inside = sorted.filter { $0.t > tStart && $0.t <= tEnd }
        guard inside.count >= 3 else { return nil }
        let times = [before.t] + inside.map(\.t) + [tEnd]
        guard zip(times, times.dropFirst()).allSatisfy({ $1 - $0 <= maxPulseGap }),
              let peak = inside.map(\.bpm).max() else { return nil }
        return peak - before.bpm
    }

    /// Замеры движения строк файла. Пустое поле становится NaN: счётчик такой замер пропустит.
    static func samples(_ rows: [Recording.MotionRow], tStart: Double, tEnd: Double) -> [MotionSample] {
        rows.filter { $0.t >= tStart && $0.t <= tEnd }.map { row in
            MotionSample(time: row.t,
                         userAcceleration: Vector3(row.uaX ?? .nan, row.uaY ?? .nan, row.uaZ ?? .nan),
                         gravity: Vector3(row.gX ?? .nan, row.gY ?? .nan, row.gZ ?? .nan))
        }
    }

    // MARK: - Чтение папки

    private static let recordFiles = [Recording.FileName.meta, Recording.FileName.sets,
                                      Recording.FileName.events, Recording.FileName.motion]

    static func load(root: URL) -> ResearchDataset {
        var dataset = ResearchDataset()
        var folders: [(path: String, url: URL)] = []
        walk(root, path: "", folders: &folders, archives: &dataset.archives)
        folders.sort { $0.path < $1.path }
        dataset.archives.sort()
        let skipped: Set<String>
        if let names = excludeList(root) {
            skipped = names
            let found = Set(folders.map(\.url.lastPathComponent))
            dataset.excludeProblems = names.subtracting(found).sorted().map { "нет записи с именем «\($0)»" }
        } else {
            skipped = []
            dataset.excludeProblems = ["файл не читается (нужна кодировка UTF-8), ни одна запись по нему не исключена"]
        }

        // Первый проход читает только мелкое и решает, какие записи берём: движение большое,
        // и читать его у лишней копии незачем.
        var kept: [Candidate] = []
        var places: [UUID: Int] = [:]
        for folder in folders {
            let name = folder.url.lastPathComponent
            let shown = folder.path.isEmpty ? name : folder.path
            if skipped.contains(name) {
                dataset.excluded.append(.init(folder: shown, reason: "названа в exclude.txt"))
                continue
            }
            guard let data = try? Data(contentsOf: folder.url.appendingPathComponent(Recording.FileName.meta)),
                  let meta = try? Recording.decodeMeta(data) else {
                dataset.excluded.append(.init(folder: shown, reason: "meta.json нет или не читается"))
                continue
            }
            let report = Recording.checkCompleteness(meta: meta,
                                                     receivedFiles: Recording.regularFiles(in: folder.url))
            let damaged = Set(report.missing + report.sizeMismatches.map(\.name))
            let intact = Set(meta.files.map(\.name)).subtracting(damaged)
            guard intact.contains(Recording.FileName.sets),
                  let sets = parse(Recording.SetRow.self, folder.url, Recording.FileName.sets) else {
                dataset.excluded.append(.init(folder: shown,
                                              reason: "sets.csv нет, не читается или размер не совпал с meta.json"))
                continue
            }
            let candidate = Candidate(shown: shown, url: folder.url, meta: meta, intact: intact, sets: sets)
            if let place = places[meta.sessionID] {
                let old = kept[place]
                let better = candidate.intact.count > old.intact.count
                dataset.excluded.append(.init(folder: better ? old.shown : shown, reason: "вторая копия того же сеанса"))
                if better { kept[place] = candidate }
            } else {
                places[meta.sessionID] = kept.count
                kept.append(candidate)
            }
        }
        dataset.sessions = kept.map(session)
        return dataset
    }

    private struct Candidate {
        var shown: String
        var url: URL
        var meta: Recording.Meta
        var intact: Set<String>
        var sets: [Recording.SetRow]
    }

    private static func session(_ candidate: Candidate) -> ResearchSession {
        func read<R: Recording.Row>(_ type: R.Type, _ name: String) -> [R]? {
            candidate.intact.contains(name) ? parse(type, candidate.url, name) : nil
        }
        let events = read(Recording.EventRow.self, Recording.FileName.events)
        let rates = read(Recording.HeartRateRow.self, Recording.FileName.heartRate)
        // Движение одной записи живёт только внутри этой функции.
        let motion = read(Recording.MotionRow.self, Recording.FileName.motion)
        let files = Recording.regularFiles(in: candidate.url)
        let removed = files[Recording.FileName.motion] == nil && files[Recording.removedMotionFileName] != nil
        let plans = Recording.setPlans(in: events ?? [], sets: candidate.sets)

        let sets = candidate.sets.map { row in
            var features = ResearchSet.Motion.unavailable
            if removed {
                features = .removed
            } else if let motion, let exercise = Exercise(rawValue: row.exercise) {
                let samples = samples(motion, tStart: row.tStart, tEnd: row.tEnd)
                if !samples.isEmpty {
                    let record = TempoTracker.analyze(samples, exercise: exercise)
                    features = .tempo(record.tempo, regularMarks: record.hasOnlyRegularMarks)
                }
            }
            return ResearchSet(row: row, plan: plans[row.setNumber], motion: features,
                               pulseRise: rates.flatMap { pulseRise($0, tStart: row.tStart, tEnd: row.tEnd) })
        }
        let times = (rates ?? []).map(\.t).filter(\.isFinite).sorted()
        return ResearchSession(folder: candidate.shown, sessionID: candidate.meta.sessionID,
                               start: candidate.meta.startAnchor.date,
                               timeZoneIdentifier: candidate.meta.timeZoneIdentifier,
                               appVersion: candidate.meta.appVersion,
                               hasEvents: events != nil, hasMotion: motion != nil, hasHeartRate: rates != nil,
                               sets: sets, readiness: Recording.readinessStamp(in: events ?? []),
                               pulseGaps: zip(times, times.dropFirst()).map { $1 - $0 })
    }

    private static func parse<R: Recording.Row>(_ type: R.Type, _ folder: URL, _ name: String) -> [R]? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? Recording.parseCSV(type, from: data)
    }

    private static func walk(_ folder: URL, path: String, folders: inout [(path: String, url: URL)],
                             archives: inout [String]) {
        let manager = FileManager.default
        let names = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        var isRecord = false
        for name in names {
            let url = folder.appendingPathComponent(name)
            let child = path.isEmpty ? name : path + "/" + name
            // Ссылки не обходим: через них можно зациклиться.
            let type = (try? manager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
            if type == .typeDirectory {
                walk(url, path: child, folders: &folders, archives: &archives)
            } else if recordFiles.contains(name) {
                isRecord = true
            } else if name.lowercased().hasSuffix(".zip") {
                archives.append(child)
            }
        }
        if isRecord { folders.append((path, folder)) }
    }

    /// exclude.txt в корне данных: по имени папки на строку, после # комментарий.
    /// Файла нет: пустой список. Файл есть, но не читается: nil.
    private static func excludeList(_ root: URL) -> Set<String>? {
        let file = root.appendingPathComponent("exclude.txt")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return Set(text.split(whereSeparator: \.isNewline).map { line in
            line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty })
    }
}
