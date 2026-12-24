import Foundation

// Подтверждение приёма от iPhone (Shared/Transfer/TransferReceipts.swift).
// Сравниваются имена и целые байты, поэтому все ожидания точные, без допусков.
// WatchConnectivity здесь не участвует: «часы» и «телефон» это две папки на диске.

func runTransferReceiptsTests(_ t: TestRunner) {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("receipts-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }

    receiptsContext(t)
    receiptsParsing(t)
    receiptsFromDisk(t, root: root.appendingPathComponent("disk"))
    receiptsMerging(t)
    receiptsSizes(t)
    receiptsFinishOutcome(t)
    guard let sample = writeSampleSession(t, root: root.appendingPathComponent("sample")) else { return }
    receiptsLostMark(t, sample: sample, root: root.appendingPathComponent("lost"))
    receiptsPartial(t, sample: sample, root: root.appendingPathComponent("partial"))
    receiptsDeletedOnPhone(t, sample: sample, root: root.appendingPathComponent("deleted"))
    receiptsForeign(t, sample: sample, root: root.appendingPathComponent("foreign"))
    receiptsWriteFailure(t, sample: sample, root: root.appendingPathComponent("failure"))
}

private let fiveFiles: Set<String> = ["meta.json", "motion.csv", "heart_rate.csv", "sets.csv", "events.csv"]
private let sent1 = Date(timeIntervalSince1970: 1_800_000_000)
private let sent2 = Date(timeIntervalSince1970: 1_800_000_060)

private func assignment(weightKg: Double) -> DayAssignment {
    DayAssignment(createdAt: sent1, dayID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
                  dayTitle: "День А", readinessZone: "yellow", readinessMultiplier: 0.75,
                  exercises: [AssignedExercise(exercise: .squat, sets: 3, reps: 8, targetReserve: .oneOrTwo,
                                               planWeightKg: 80, weightKg: weightKg)])
}

/// Файл известного размера.
private func put(_ bytes: Int, _ name: String, in folder: URL) {
    makeFolder(folder)
    try? Data(repeating: 0x61, count: bytes).write(to: folder.appendingPathComponent(name))
}

private func plan(_ folder: URL, inFlight: Set<String> = []) -> Transfer.SendPlan? {
    if case .closed(let plan) = Transfer.inspectFolder(folder, inFlight: inFlight) { plan } else { nil }
}

private func contents(_ folder: URL) -> [String: Data] {
    Recording.regularFiles(in: folder).keys.reduce(into: [:]) {
        $0[$1] = try? Data(contentsOf: folder.appendingPathComponent($1))
    }
}

private func receiptsContext(_ t: TestRunner) {
    t.section("Подтверждение: общий словарь с заданием")
    let receipts: Transfer.Receipts = ["A": ["meta.json": 200]]
    do {
        let first = try Transfer.context(["other": 7], replacingAssignment: assignment(weightKg: 60), sentAt: sent1)
        let both = Transfer.context(first, replacingReceipts: receipts, sentAt: sent2)
        t.check(both.keys.sorted() == ["assignment", "other", "receipts", "sent_at"], "ключи: \(both.keys.sorted())")
        t.check(both["assignment"] as? Data != nil && both["assignment"] as? Data == first["assignment"] as? Data
                    && Transfer.parseAssignmentContext(both) == .assignment(assignment(weightKg: 60)),
                "подтверждение после задания: задание осталось байт в байт")
        t.check(both["other"] as? Int == 7, "чужой ключ сохранён")

        let newPlan = try Transfer.context(both, replacingAssignment: assignment(weightKg: 70), sentAt: sent2)
        t.check(Transfer.parseReceipts(newPlan) == receipts
                    && Transfer.parseAssignmentContext(newPlan) == .assignment(assignment(weightKg: 70)),
                "новое задание после подтверждения: задание новое, подтверждение прежнее")

        let again = Transfer.context(both, replacingReceipts: receipts, sentAt: sent1)
        t.check(!NSDictionary(dictionary: both).isEqual(to: again), "то же подтверждение позже: словарь другой, система его передаст")
    } catch {
        t.check(false, "сборка словаря прервана ошибкой: \(error)")
    }
    var broken = assignment(weightKg: 60)
    broken.exercises = []
    t.check((try? Transfer.context(["receipts": receipts], replacingAssignment: broken, sentAt: sent1)) == nil,
            "неверное задание (без упражнений) не отправляется")
}

private func receiptsParsing(_ t: TestRunner) {
    t.section("Подтверждение: разбор словаря")
    // 50 сеансов по пять файлов: наибольший словарь, который собирает iPhone.
    let full: Transfer.Receipts = Dictionary(uniqueKeysWithValues: (0..<50).map {
        ("2026-12-\(10 + $0 % 20)_21-02-\(10 + $0)_d53eb1",
         ["meta.json": 1700, "motion.csv": 28_500_000, "heart_rate.csv": 40_000, "sets.csv": 900, "events.csv": 900])
    })
    do {
        let context = Transfer.context([:], replacingReceipts: full, sentAt: sent1)
        let plist = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        let back = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] ?? [:]
        t.check(Transfer.parseReceipts(back) == full, "50 сеансов переживают PropertyListSerialization, размер \(plist.count) байт")
    } catch {
        t.check(false, "словарь не сериализуется: \(error)")
    }
    t.check(Transfer.parseReceipts([:]) == nil, "ключа нет: nil")
    t.check(Transfer.parseReceipts(["receipts": "текст"]) == nil, "строка вместо словаря: nil")
    t.check(Transfer.parseReceipts(["receipts": ["A": ["x": "10"]]]) == nil, "размер строкой: nil")
    t.check(Transfer.parseReceipts(["receipts": [String: Any]()]) == [:], "пустой словарь: пустое подтверждение, а не nil")
}

private func receiptsFromDisk(_ t: TestRunner, root: URL) {
    t.section("Подтверждение: что лежит на iPhone")
    put(10, "a.csv", in: root.appendingPathComponent("S1"))
    put(20, "b.csv", in: root.appendingPathComponent("S1"))
    put(99, ".incoming-x.tmp", in: root.appendingPathComponent("S1"))
    put(30, "a.csv", in: root.appendingPathComponent("S2"))
    makeFolder(root.appendingPathComponent("S3-empty"))
    put(5, "note.txt", in: root)
    let found = Transfer.receiptsOnDisk(sessionsRoot: root)
    t.check(found == ["S1": ["a.csv": 10, "b.csv": 20], "S2": ["a.csv": 30]],
            "получено \(found); ожидались S1 и S2 без временного файла, пустой папки и файла в корне")
    t.check(Transfer.receiptsOnDisk(sessionsRoot: root.appendingPathComponent("nowhere")).isEmpty, "нет корня: пусто")
}

private func receiptsMerging(_ t: TestRunner) {
    t.section("Подтверждение: объединение с прошлым и предел")
    let merged = Transfer.mergedReceipts(previous: ["A": ["x": 10, "y": 20], "E": [:]], onDisk: ["A": ["x": 11], "B": ["z": 5]])
    t.check(merged == ["A": ["x": 11, "y": 20], "B": ["z": 5]],
            "получено \(merged); ожидалось A: x 11 (с диска), y 20 (из прошлого), B: z 5, пустой E нет")
    let names = (0...50).map { "2026-12-01_10-\(10 + $0)" }
    let many = Dictionary(uniqueKeysWithValues: names.map { ($0, ["meta.json": 1]) })
    let kept = Transfer.mergedReceipts(previous: [:], onDisk: many)
    t.check(Set(names).subtracting(kept.keys) == [names[0]] && kept.count == 50,
            "51 папка при пределе 50: осталось \(kept.count), выпала \(Set(names).subtracting(kept.keys))")
    t.check(Transfer.mergedReceipts(previous: many, onDisk: many, limit: 0).isEmpty, "предел 0: пусто")
}

private func receiptsSizes(_ t: TestRunner) {
    t.section("Подтверждение: сравнение размеров")
    let meta = planMeta([("a.csv", 50), ("b.csv", 70)])
    func check(_ metaBytes: Int?, _ received: [String: Int], _ expected: Set<String>, _ text: String,
               meta: Recording.Meta = meta) {
        let got = Transfer.confirmedFiles(meta: meta, metaBytes: metaBytes, received: received)
        t.check(got == expected, "\(text): \(got.sorted()); ожидалось \(expected.sorted())")
    }
    let all = ["meta.json": 200, "a.csv": 50, "b.csv": 70]
    check(200, all, ["meta.json", "a.csv", "b.csv"], "всё совпало")
    check(200, all.merging(["b.csv": 69]) { $1 }, ["meta.json", "a.csv"], "b.csv короче на байт")
    check(200, all.merging(["meta.json": 199]) { $1 }, ["a.csv", "b.csv"], "meta.json короче на байт")
    check(nil, all, ["a.csv", "b.csv"], "размер meta.json на часах неизвестен")
    check(200, all.merging(["c.csv": 1]) { $1 }, ["meta.json", "a.csv", "b.csv"], "лишний c.csv")
    check(200, [:], [], "ничего не получено")
    check(200, ["a.csv": 70], [], "a.csv в meta дважды (50 и 70), получено 70",
          meta: planMeta([("a.csv", 50), ("a.csv", 70)]))
    check(200, ["meta.json": 5], [], "meta.json внутри своего списка не учитывается",
          meta: planMeta([("meta.json", 5)]))
}

private func receiptsLostMark(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Подтверждение: файлы на iPhone есть, отметок на часах нет (случай 22.12.2026)")
    let watchRoot = root.appendingPathComponent("watch"), phoneRoot = root.appendingPathComponent("phone")
    let watch = copySession(sample, to: watchRoot)
    _ = copySession(sample, to: phoneRoot)
    let before = contents(watch)
    t.check(Set(plan(watch)?.toSend ?? []) == fiveFiles, "до подтверждения к отправке \(plan(watch)?.toSend ?? [])")

    let receipts = Transfer.receiptsOnDisk(sessionsRoot: phoneRoot)
    let result = Transfer.applyReceipts(receipts, sessionsRoot: watchRoot)
    t.check(Set(result.confirmed.map(\.fileName)) == fiveFiles && result.confirmed.count == 5 && result.failure == nil,
            "новых отметок \(result.confirmed.count), ожидалось 5; ошибка \(result.failure ?? "нет")")
    // Даже если система всё ещё числит все пять в очереди.
    for inFlight in [[], fiveFiles] {
        let after = plan(watch, inFlight: inFlight)
        t.check(after?.status == .delivered && after?.toSend == [],
                "в очереди \(inFlight.count): статус delivered, к отправке \(after?.toSend ?? ["нет плана"])")
    }
    let afterFiles = contents(watch)
    t.check(before.count == 5 && before.allSatisfy { afterFiles[$0.key] == $0.value }, "пять файлов на часах целы, байт в байт")

    let again = Transfer.applyReceipts(receipts, sessionsRoot: watchRoot)
    t.check(again.confirmed.isEmpty && contents(watch) == afterFiles, "то же подтверждение ещё раз: новых отметок \(again.confirmed.count), файлы не изменились")
}

private func receiptsPartial(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Подтверждение: motion.csv на iPhone короче на байт")
    let watchRoot = root.appendingPathComponent("watch"), phoneRoot = root.appendingPathComponent("phone")
    let watch = copySession(sample, to: watchRoot)
    let motion = copySession(sample, to: phoneRoot).appendingPathComponent("motion.csv")
    let data = (try? Data(contentsOf: motion)) ?? Data()
    try? data.dropLast().write(to: motion)
    let result = Transfer.applyReceipts(Transfer.receiptsOnDisk(sessionsRoot: phoneRoot), sessionsRoot: watchRoot)
    t.check(Set(result.confirmed.map(\.fileName)) == fiveFiles.subtracting(["motion.csv"]) && plan(watch)?.toSend == ["motion.csv"],
            "отмечено \(result.confirmed.count) из 5, к отправке \(plan(watch)?.toSend ?? [])")
}

private func receiptsDeletedOnPhone(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Подтверждение: запись удалили на iPhone")
    let received = [sample.lastPathComponent: Recording.regularFiles(in: sample)]
    let knownRoot = root.appendingPathComponent("known")
    let known = copySession(sample, to: knownRoot)
    _ = Transfer.applyReceipts(received, sessionsRoot: knownRoot)
    _ = Transfer.applyReceipts([:], sessionsRoot: knownRoot)
    t.check(plan(known)?.status == .delivered && plan(known)?.toSend == [],
            "часы уже знали, пришло пустое подтверждение: отметки не сняты, пересылки нет")

    let lateRoot = root.appendingPathComponent("late")
    let late = copySession(sample, to: lateRoot)
    _ = Transfer.applyReceipts(Transfer.mergedReceipts(previous: received, onDisk: [:]), sessionsRoot: lateRoot)
    t.check(plan(late)?.status == .delivered && plan(late)?.toSend == [],
            "часы ещё не знали: прошлое подтверждение сохранилось, пересылки нет")
}

private func receiptsForeign(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Подтверждение: опасные, чужие и негодные папки")
    let watchRoot = root.appendingPathComponent("Sessions", isDirectory: true)
    let good = copySession(sample, to: watchRoot)
    // Верный meta.json уровнем выше и в a/b: без проверки имени отметка появилась бы там.
    let meta = (try? Data(contentsOf: sample.appendingPathComponent("meta.json"))) ?? Data()
    let nested = watchRoot.appendingPathComponent("a/b", isDirectory: true)
    let open = watchRoot.appendingPathComponent("open", isDirectory: true)
    let bad = watchRoot.appendingPathComponent("bad", isDirectory: true)
    [nested, open, bad].forEach(makeFolder)
    try? meta.write(to: root.appendingPathComponent("meta.json"))
    try? meta.write(to: nested.appendingPathComponent("meta.json"))
    put(10, "motion.csv", in: open)
    put(1, "meta.json", in: bad)

    let received = Recording.regularFiles(in: sample)
    var receipts: Transfer.Receipts = [good.lastPathComponent: received]
    for name in ["..", "a/b", "unknown", "open", "bad"] { receipts[name] = received }
    receipts["open"] = ["motion.csv": 10]
    receipts["bad"] = ["meta.json": 1]
    let result = Transfer.applyReceipts(receipts, sessionsRoot: watchRoot)
    t.check(result.confirmed.count == 5 && result.confirmed.allSatisfy { $0.folderName == good.lastPathComponent }
                && plan(good)?.status == .delivered && result.failure == nil,
            "отмечена только верная папка: \(result.confirmed.count) файлов")
    let marked = [root, nested, open, bad].filter {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent(Transfer.stateFileName).path)
    }
    t.check(marked.isEmpty, "transfer_state.json в чужих местах: \(marked.map(\.lastPathComponent)), ожидалось пусто")
    t.check(!FileManager.default.fileExists(atPath: watchRoot.appendingPathComponent("unknown").path), "незнакомая папка не создана")
}

private func receiptsWriteFailure(_ t: TestRunner, sample: URL, root: URL) {
    t.section("Подтверждение: отметка не записывается")
    let locked = copySession(sample, to: root)
    let other = root.appendingPathComponent("z-other", isDirectory: true)
    try? FileManager.default.copyItem(at: sample, to: other)
    let received = Recording.regularFiles(in: sample)
    // Папка только для чтения (не работает от имени root, как и проверка замены файла).
    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    let result = Transfer.applyReceipts([locked.lastPathComponent: received, "z-other": received], sessionsRoot: root)
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
    t.check(result.failure != nil && result.confirmed.count == 5 && result.confirmed.allSatisfy { $0.folderName == "z-other" },
            "ошибка сообщена (\(result.failure != nil)), следующая папка отмечена: \(result.confirmed.count) файлов")
}

private func receiptsFinishOutcome(_ t: TestRunner) {
    t.section("Конец передачи: подпись и ошибка")
    let tag = Transfer.FileTag(folderName: "S", fileName: "motion.csv")
    let cases: [(Transfer.FileTag?, String?, Transfer.FinishOutcome)] = [
        (tag, nil, .delivered(tag)), (tag, "сбой", .failed(tag, "сбой")),
        (nil, "сбой", .failed(nil, "сбой")), (nil, nil, .unsigned),
    ]
    var stats = Transfer.FinishStats()
    for (tag, errorText, expected) in cases {
        let got = Transfer.finishOutcome(tag: tag, errorText: errorText)
        t.check(got == expected, "подпись \(tag != nil), ошибка \(errorText != nil): \(got)")
        stats.add(got, unsignedReason: tag == nil ? "missingMetadata" : nil)
    }
    t.check(stats.signed == 1 && stats.failed == 2 && stats.unsigned == 1 && stats.lastUnsignedReason == "missingMetadata",
            "счётчики: с подписью \(stats.signed), ошибок \(stats.failed), без подписи \(stats.unsigned), причина \(stats.lastUnsignedReason ?? "nil")")
    let back = (try? JSONEncoder().encode(stats)).flatMap { try? JSONDecoder().decode(Transfer.FinishStats.self, from: $0) }
    t.check(back == stats, "счётчики туда и обратно через JSON")
}
