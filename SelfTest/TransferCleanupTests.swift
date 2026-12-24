import Foundation

// Удаление записей с часов (Shared/Transfer/TransferCleanup.swift).
// Сравниваются имена, байты и наличие папок, поэтому все ожидания точные, без допусков.

func runTransferCleanupTests(_ t: TestRunner) {
    let root = fileManager.temporaryDirectory
        .appendingPathComponent("cleanup-selftest-" + UUID().uuidString, isDirectory: true)
    defer { try? fileManager.removeItem(at: root) }

    cleanupKeepsNewest(t)
    cleanupNeedsFullReceipt(t)
    cleanupNeedsKnownFolder(t)
    cleanupMoment(t)
    guard let sample = writeSampleSession(t, root: root.appendingPathComponent("sample")) else { return }
    func disk(_ name: String) -> Disk { Disk(base: root.appendingPathComponent(name, isDirectory: true), sample: sample) }
    cleanupOnDisk(t, disk("plain"))
    cleanupIgnoresMarks(t, disk("marks"))
    cleanupSpecialFolders(t, disk("special"))
    cleanupLinks(t, disk("link-to-session"), disk("link-inside"), disk("link-root"), disk("link-trash"))
    cleanupUnsafeNames(t, disk("names"))
    cleanupAfterCrash(t, disk("crash"))
    cleanupEraseFails(t, disk("immutable"))
    cleanupFailures(t, disk("locked"), disk("locked-trash"), disk("no-trash"))
    cleanupTrashReadOnly(t, disk("read-only-trash"))
    cleanupFirstFailure(t, disk("two-locked"))
    cleanupLateMessages(t, disk("late"))
}

private var fileManager: FileManager { FileManager.default }

// MARK: - Решение без диска

private let fullReceipt = ["meta.json": 200, "a.csv": 50, "b.csv": 70]

/// Запись с началом `start` секунд; имя по умолчанию в том же порядке, что и время.
private func stored(_ start: Int, name: String? = nil) -> Transfer.StoredSession {
    var meta = planMeta([("a.csv", 50), ("b.csv", 70)])
    meta.folderName = name ?? "S\(start)"
    meta.startAnchor.unixTimeS = Double(start)
    return Transfer.StoredSession(folderName: meta.folderName, meta: meta, files: fullReceipt, hasOtherItems: false)
}

/// Подтверждены все записи целиком, кроме перечисленных в `changes`.
private func decide(_ sessions: [Transfer.StoredSession], _ changes: Transfer.Receipts = [:],
                    inFlight: Set<Transfer.FileTag> = []) -> [String] {
    let all = Dictionary(uniqueKeysWithValues: sessions.map { ($0.folderName, fullReceipt) })
    return Transfer.foldersToDelete(sessions, receipts: all.merging(changes) { $1 }, inFlight: inFlight)
}

private func cleanupKeepsNewest(_ t: TestRunner) {
    t.section("Удаление с часов: остаются три последние записи")
    func check(_ sessions: [Transfer.StoredSession], _ expected: [String], _ text: String) {
        let got = decide(sessions)
        t.check(got == expected, "\(text): удалить \(got), ожидалось \(expected)")
    }
    check((1...5).map { stored($0) }, ["S1", "S2"], "пять записей")
    check([4, 1, 5, 2, 3].map { stored($0) }, ["S1", "S2"], "те же пять вперемешку")
    for count in [0, 1, 3] { check((0..<count).map { stored($0) }, [], "записей \(count)") }
    check((1...4).map { stored($0) }, ["S1"], "записей 4")
    check([stored(1, name: "Z"), stored(2, name: "A"), stored(3, name: "B"), stored(4, name: "C")], ["Z"],
          "у самой старой имя самое позднее")
    check(["D", "B", "A", "C"].map { stored(7, name: $0) }, ["A"], "начало у всех одно, решает имя")
}

private func cleanupNeedsFullReceipt(_ t: TestRunner) {
    t.section("Удаление с часов: iPhone получил не всё")
    let four = (1...4).map { stored($0) }
    let cases: [(String, [String: Int])] = [
        ("нет b.csv", ["meta.json": 200, "a.csv": 50]),
        ("b.csv 69 байт вместо 70", ["meta.json": 200, "a.csv": 50, "b.csv": 69]),
        ("meta.json 199 байт вместо 200", ["meta.json": 199, "a.csv": 50, "b.csv": 70]),
        ("нет meta.json", ["a.csv": 50, "b.csv": 70]),
    ]
    for (text, received) in cases {
        let got = decide(four, ["S1": received])
        t.check(got.isEmpty, "\(text): удалить \(got), ожидалось пусто")
    }
    let others = Dictionary(uniqueKeysWithValues: ["S2", "S3", "S4"].map { ($0, fullReceipt) })
    t.check(Transfer.foldersToDelete(four, receipts: others, inFlight: []).isEmpty, "папки нет в подтверждении: пусто")
    t.check(Transfer.foldersToDelete(four, receipts: [:], inFlight: []).isEmpty, "подтверждение пусто: пусто")

    let five = (1...5).map { stored($0) }
    t.check(decide(five, ["S1": [:]]) == ["S2"], "самая старая не получена, вторая получена: \(decide(five, ["S1": [:]]))")
    let newest = decide(four, ["S2": [:], "S3": [:], "S4": [:]])
    t.check(newest == ["S1"], "три новые не получены, но место среди трёх занимают: \(newest)")
}

private func cleanupNeedsKnownFolder(_ t: TestRunner) {
    t.section("Удаление с часов: состав папки и очередь")
    func check(_ expected: [String], _ text: String, _ change: (inout Transfer.StoredSession) -> Void) {
        var sessions = (1...4).map { stored($0) }
        change(&sessions[0])
        // Подтверждён и лишний файл: решать должен состав папки, а не нехватка подтверждения.
        let got = decide(sessions, ["S1": fullReceipt.merging(["events.csv": 5]) { $1 }])
        t.check(got == expected, "\(text): удалить \(got), ожидалось \(expected)")
    }
    check([], "events.csv на диске есть, в meta.files нет") { $0.files["events.csv"] = 5 }
    check([], "a.csv на диске нет") { $0.files["a.csv"] = nil }
    check([], "a.csv на диске 49 байт, в meta.json и у iPhone 50") { $0.files["a.csv"] = 49 }
    check([], "в папке есть не только файлы") { $0.hasOtherItems = true }
    check(["S1"], "transfer_state.json не мешает") { $0.files[Transfer.stateFileName] = 30 }

    // На диске и у iPhone поровну, но запись закрывали с другим размером: файл изменился после.
    var changed = (1...4).map { stored($0) }
    changed[0].files["a.csv"] = 49
    let shrunk = decide(changed, ["S1": fullReceipt.merging(["a.csv": 49]) { $1 }])
    t.check(shrunk.isEmpty, "a.csv на диске и у iPhone 49 байт, в meta.json 50: удалить \(shrunk), ожидалось пусто")

    var bare = stored(1)
    bare.meta.files = []
    bare.files = ["meta.json": 200]
    let onlyMeta = decide([bare] + (2...4).map { stored($0) }, ["S1": ["meta.json": 200]])
    t.check(onlyMeta == ["S1"], "список файлов пуст, есть только meta.json: \(onlyMeta)")

    let four = (1...4).map { stored($0) }
    let own = decide(four, inFlight: [Transfer.FileTag(folderName: "S1", fileName: "b.csv")])
    t.check(own.isEmpty, "b.csv самой старой ещё в очереди: удалить \(own), ожидалось пусто")
    let other = decide(four, inFlight: [Transfer.FileTag(folderName: "S2", fileName: "b.csv")])
    t.check(other == ["S1"], "в очереди файл другой записи: \(other)")
}

private func cleanupMoment(_ t: TestRunner) {
    t.section("Удаление с часов: только вне тренировки")
    for phase in [WatchFlow.Phase.notStarted, .betweenSets, .inSet, .labeling, .finished] {
        for isStarting in [false, true] {
            let got = Transfer.canCleanUp(during: phase, isStarting: isStarting)
            t.check(got == (phase == .notStarted && !isStarting), "\(phase), запускается \(isStarting): \(got)")
        }
    }
}

// MARK: - На диске

/// «Часы» на диске: Sessions и SessionsTrash рядом.
private struct Disk {
    let base: URL
    let sample: URL
    var sessions: URL { base.appendingPathComponent("Sessions", isDirectory: true) }
    var trash: URL { base.appendingPathComponent("SessionsTrash", isDirectory: true) }
    /// Имена в порядке времени начала.
    var names: [String] { Recording.sessionFolderNames(in: sessions) }

    func folder(_ name: String) -> URL { sessions.appendingPathComponent(name, isDirectory: true) }

    /// Настоящая запись из образца со своим именем и началом. Возвращает имя.
    @discardableResult
    func add(_ index: Int, in root: URL? = nil) -> String {
        let name = "2026-12-0\(index)_10-00-00_aaaaaa"
        let target = (root ?? sessions).appendingPathComponent(name, isDirectory: true)
        makeFolder(target.deletingLastPathComponent())
        try? fileManager.copyItem(at: sample, to: target)
        writeMeta(to: target, folderName: name, start: Double(index))
        return name
    }

    func writeMeta(to folder: URL, folderName: String, start: Double) {
        guard let data = try? Data(contentsOf: sample.appendingPathComponent("meta.json")),
              var meta = try? Recording.decodeMeta(data) else { return }
        meta.folderName = folderName
        meta.startAnchor.unixTimeS = start
        try? Recording.encodeMeta(meta).write(to: folder.appendingPathComponent("meta.json"))
    }

    /// Что прислал бы iPhone, получивший все нынешние записи целиком.
    func receipts() -> Transfer.Receipts {
        names.reduce(into: [:]) {
            $0[$1] = Recording.regularFiles(in: folder($1)).filter { $0.key != Transfer.stateFileName }
        }
    }

    func cleanUp(_ receipts: Transfer.Receipts) -> Transfer.CleanupResult {
        Transfer.cleanUp(sessionsRoot: sessions, receipts: receipts, inFlight: [])
    }

    /// Содержимое записи; пусто, если её нет.
    func contents(_ name: String) -> [String: Data] {
        Recording.regularFiles(in: folder(name)).keys.reduce(into: [:]) {
            $0[$1] = try? Data(contentsOf: folder(name).appendingPathComponent($1))
        }
    }
}

/// nil: папки нет.
private func items(_ folder: URL) -> [String]? {
    (try? fileManager.contentsOfDirectory(atPath: folder.path))?.sorted()
}

private func setMode(_ mode: Int, _ folder: URL) {
    try? fileManager.setAttributes([.posixPermissions: mode], ofItemAtPath: folder.path)
}

private func setImmutable(_ value: Bool, _ file: URL) {
    try? fileManager.setAttributes([.immutable: value], ofItemAtPath: file.path)
}

private func cleanupOnDisk(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: на диске")
    let nowhere = disk.cleanUp([:])
    t.check(nowhere == Transfer.CleanupResult() && items(disk.base) == nil, "папки Sessions нет: ничего не создано, ошибки нет")

    let names = (1...5).map { disk.add($0) }
    let receipts = disk.receipts()
    let before = names.map(disk.contents)
    let result = disk.cleanUp(receipts)
    t.check(result.deleted == Array(names.prefix(2)) && result.failure == nil,
            "удалено \(result.deleted), ожидались две старые; ошибка \(result.failure ?? "нет")")
    t.check(disk.names == Array(names.suffix(3)), "в Sessions осталось \(disk.names.count), ожидались 3 новые")
    t.check(before.allSatisfy { $0.count == 5 } && names.suffix(3).map(disk.contents) == Array(before.suffix(3)),
            "три оставшиеся целы, байт в байт")
    t.check(items(disk.trash) == [], "SessionsTrash: \(items(disk.trash) ?? ["нет папки"]), ожидалась пустая")
    let again = disk.cleanUp(receipts)
    t.check(again == Transfer.CleanupResult() && disk.names == Array(names.suffix(3)), "второй вызов: удалять нечего, три на месте")
}

private func cleanupIgnoresMarks(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: отметок transfer_state.json недостаточно")
    let names = (1...5).map { disk.add($0) }
    for name in names {
        for file in disk.contents(name).keys { try? Transfer.markDelivered(fileName: file, in: disk.folder(name)) }
    }
    // Файл в том виде, в каком его писали прежние версии.
    let old = #"{"delivered":["events.csv","heart_rate.csv","meta.json","motion.csv","sets.csv"]}"#
    try? Data(old.utf8).write(to: disk.folder(names[0]).appendingPathComponent(Transfer.stateFileName))
    let delivered = names.filter {
        if case .closed(let plan) = Transfer.inspectFolder(disk.folder($0), inFlight: []) { plan.status == .delivered } else { false }
    }
    t.check(delivered == names, "все пять отмечены доставленными, в том числе по файлу старого вида: \(delivered.count)")
    let result = disk.cleanUp([:])
    t.check(result == Transfer.CleanupResult() && disk.names == names, "iPhone ничего не подтвердил: на месте \(disk.names.count) из 5")
}

private func cleanupSpecialFolders(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: оборванные и нечитаемые")
    let closed = (1...4).map { disk.add($0) }
    let special = (5...7).map { disk.add($0) }
    try? fileManager.removeItem(at: disk.folder(special[0]).appendingPathComponent("meta.json"))
    try? Data("{".utf8).write(to: disk.folder(special[1]).appendingPathComponent("meta.json"))
    disk.writeMeta(to: disk.folder(special[2]), folderName: closed[0], start: 7)
    let before = special.map(disk.contents)
    let result = disk.cleanUp(disk.receipts())
    t.check(result.deleted == [closed[0]] && result.failure == nil,
            "четыре закрытые и три новее без meta.json, с испорченным и с чужим: удалено \(result.deleted), ожидалась одна \(closed[0])")
    t.check(before.map(\.count) == [4, 5, 5] && special.map(disk.contents) == before, "три особые папки целы, байт в байт")
}

private func cleanupLinks(_ t: TestRunner, _ toSession: Disk, _ inside: Disk, _ asRoot: Disk, _ asTrash: Disk) {
    t.section("Удаление с часов: символьные ссылки")
    // Запись вне Sessions, в Sessions на неё только ссылка, самая старая по времени.
    let outside = toSession.base.appendingPathComponent("outside", isDirectory: true)
    let linked = toSession.add(1, in: outside)
    let real = (2...4).map { toSession.add($0) }
    let target = outside.appendingPathComponent(linked, isDirectory: true)
    try? fileManager.createSymbolicLink(at: toSession.folder(linked), withDestinationURL: target)
    let first = toSession.cleanUp(toSession.receipts())
    t.check(first == Transfer.CleanupResult() && items(target)?.count == 5 && toSession.names == [linked] + real,
            "ссылка на старую запись: удалено \(first.deleted), файлов у цели \(items(target)?.count ?? 0), ссылка на месте")
    // Та же ссылка, но самая новая: будь она в счёте трёх, удалилась бы старшая из настоящих.
    let newest = toSession.add(9, in: outside)
    try? fileManager.createSymbolicLink(at: toSession.folder(newest),
                                        withDestinationURL: outside.appendingPathComponent(newest, isDirectory: true))
    let second = toSession.cleanUp(toSession.receipts())
    t.check(second.deleted.isEmpty && toSession.names == [linked] + real + [newest],
            "ссылка на новую запись в счёт трёх не идёт: удалено \(second.deleted)")
    t.check(!Transfer.sessionFolderExists(linked, in: toSession.sessions) && Transfer.sessionFolderExists(real[0], in: toSession.sessions),
            "sessionFolderExists: ссылка false, настоящая папка true")

    let names = (1...4).map { inside.add($0) }
    try? fileManager.createSymbolicLink(at: inside.folder(names[0]).appendingPathComponent("link"), withDestinationURL: inside.sample)
    let withLink = inside.cleanUp(inside.receipts())
    t.check(withLink.deleted.isEmpty && inside.names == names, "ссылка внутри старой записи: удалено \(withLink.deleted)")

    let elsewhere = asRoot.base.appendingPathComponent("elsewhere", isDirectory: true)
    let hidden = (1...4).map { asRoot.add($0, in: elsewhere) }
    try? fileManager.createSymbolicLink(at: asRoot.sessions, withDestinationURL: elsewhere)
    let throughLink = asRoot.cleanUp(asRoot.receipts())
    t.check(throughLink.deleted.isEmpty && throughLink.failure != nil && items(elsewhere) == hidden,
            "Sessions это ссылка: на месте \(items(elsewhere)?.count ?? 0) из 4, ошибка «\(throughLink.failure ?? "нет")»")

    let kept = (1...4).map { asTrash.add($0) }
    let foreign = asTrash.base.appendingPathComponent("foreign", isDirectory: true)
    makeFolder(foreign)
    try? Data("чужое".utf8).write(to: foreign.appendingPathComponent("note.txt"))
    try? fileManager.createSymbolicLink(at: asTrash.trash, withDestinationURL: foreign)
    let trashLink = asTrash.cleanUp(asTrash.receipts())
    t.check(items(foreign) == ["note.txt"] && asTrash.names == kept && trashLink.deleted.isEmpty && trashLink.failure != nil,
            "SessionsTrash это ссылка: по ней лежит \(items(foreign) ?? []), записей \(asTrash.names.count) из 4, ошибка «\(trashLink.failure ?? "нет")»")
}

private func cleanupUnsafeNames(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: опасные имена в подтверждении")
    let names = (1...4).map { disk.add($0) }
    let nested = disk.folder("a").appendingPathComponent("b", isDirectory: true)
    makeFolder(nested)
    disk.writeMeta(to: nested, folderName: "a/b", start: 0)
    disk.writeMeta(to: disk.base, folderName: "..", start: 0)
    var receipts = disk.receipts()
    receipts["a/b"] = Recording.regularFiles(in: nested)
    receipts[".."] = Recording.regularFiles(in: disk.base)
    let result = disk.cleanUp(receipts)
    t.check(receipts["a/b"]?.count == 1 && receipts[".."]?.count == 1
                && items(nested) == ["meta.json"] && items(disk.base)?.contains("meta.json") == true && result.deleted == [names[0]],
            "файлы в a/b и уровнем выше целы, удалено только \(result.deleted)")
    for name in ["..", "a/b", ".", ""] {
        t.check(!Transfer.sessionFolderExists(name, in: disk.sessions), "sessionFolderExists(\"\(name)\"): false")
    }
}

private func cleanupAfterCrash(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: прошлое удаление оборвалось")
    let names = (1...2).map { disk.add($0) }
    // Состояние после остановки сразу за переносом и на середине стирания.
    let half = disk.add(3, in: disk.base.appendingPathComponent(Transfer.trashFolderName, isDirectory: true))
    try? fileManager.removeItem(at: disk.trash.appendingPathComponent(half).appendingPathComponent("motion.csv"))
    t.check(items(disk.trash.appendingPathComponent(half))?.count == 4 && disk.names == names,
            "остаток из 4 файлов лежит в SessionsTrash, среди записей его нет: \(disk.names.count)")
    let result = disk.cleanUp([:])
    t.check(result == Transfer.CleanupResult() && items(disk.trash) == [] && disk.names == names,
            "после уборки в SessionsTrash \(items(disk.trash)?.count ?? -1), записей \(disk.names.count) из 2")
}

/// Прошлая проверка кладёт остаток в SessionsTrash сама и не видит, где стирает `cleanUp`.
/// Здесь стирание срывается по-настоящему: файл с флагом immutable удалить нельзя, а папку
/// с ним перенести можно.
private func cleanupEraseFails(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: запись не стирается")
    let names = (1...4).map { disk.add($0) }
    let receipts = disk.receipts()
    let before = names.map(disk.contents)
    setImmutable(true, disk.folder(names[0]).appendingPathComponent("motion.csv"))
    let result = disk.cleanUp(receipts)
    let leftovers = items(disk.trash) ?? []
    // Файл ищем в обоих местах: с неснятым флагом временная папка теста не удалится.
    for folder in [disk.folder(names[0])] + leftovers.map({ disk.trash.appendingPathComponent($0) }) {
        setImmutable(false, folder.appendingPathComponent("motion.csv"))
    }
    t.check(disk.names == Array(names.suffix(3)) && names.suffix(3).map(disk.contents) == Array(before.suffix(3)),
            "нестёртой записи в Sessions нет: записей \(disk.names.count), ожидались 3 новые, байт в байт")
    let left = leftovers.first.flatMap { items(disk.trash.appendingPathComponent($0)) } ?? []
    t.check(leftovers.count == 1 && left.contains("motion.csv") && result.deleted == [names[0]] && result.failure != nil,
            "остатков в SessionsTrash \(leftovers.count), в нём \(left); ошибка сообщена \(result.failure != nil)")
    let retry = disk.cleanUp(receipts)
    t.check(retry == Transfer.CleanupResult() && items(disk.trash) == [] && disk.names == Array(names.suffix(3)),
            "флаг сняли: следующая уборка стёрла остаток, три записи на месте, ошибки нет")
}

private func cleanupFailures(_ t: TestRunner, _ locked: Disk, _ lockedTrash: Disk, _ noTrash: Disk) {
    t.section("Удаление с часов: сбой с одной папкой")
    // Папка только для чтения не переносится и не стирается (не работает от имени root).
    let names = (1...5).map { locked.add($0) }
    let before = locked.contents(names[0])
    setMode(0o555, locked.folder(names[0]))
    let result = locked.cleanUp(locked.receipts())
    setMode(0o755, locked.folder(names[0]))
    t.check(result.deleted == [names[1]] && result.failure != nil && locked.names == [names[0]] + names.suffix(3),
            "самая старая не переносится: удалена вторая \(result.deleted), ошибка сообщена \(result.failure != nil)")
    t.check(before.count == 5 && locked.contents(names[0]) == before, "запись, которая не перенеслась, цела байт в байт")

    let others = (1...4).map { lockedTrash.add($0) }
    // Имя как у записи, которую сейчас удалят: остаток не должен помешать её переносу.
    let stuck = lockedTrash.trash.appendingPathComponent(others[0], isDirectory: true)
    makeFolder(stuck)
    try? Data("x".utf8).write(to: stuck.appendingPathComponent("motion.csv"))
    setMode(0o555, stuck)
    let blocked = lockedTrash.cleanUp(lockedTrash.receipts())
    t.check(blocked.deleted == [others[0]] && blocked.failure != nil && items(lockedTrash.trash) == [others[0]],
            "остаток с тем же именем не стирается: удалено \(blocked.deleted), в SessionsTrash \(items(lockedTrash.trash) ?? [])")
    setMode(0o755, stuck)
    let retry = lockedTrash.cleanUp(lockedTrash.receipts())
    t.check(retry == Transfer.CleanupResult() && items(lockedTrash.trash) == [], "права вернули: следующая уборка стёрла остаток, ошибки нет")

    let kept = (1...4).map { noTrash.add($0) }
    try? Data("x".utf8).write(to: noTrash.base.appendingPathComponent(Transfer.trashFolderName))
    let onFile = noTrash.cleanUp(noTrash.receipts())
    t.check(onFile.deleted.isEmpty && onFile.failure != nil && noTrash.names == kept,
            "на месте SessionsTrash файл: записей \(noTrash.names.count) из 4, ошибка «\(onFile.failure ?? "нет")»")
}

/// Права только на чтение у самой SessionsTrash: перенести в неё нельзя, а стереть запись
/// на месте было бы можно. Не вышло перенести, значит запись остаётся.
private func cleanupTrashReadOnly(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: в SessionsTrash нельзя писать")
    let names = (1...4).map { disk.add($0) }
    let before = names.map(disk.contents)
    makeFolder(disk.trash)
    setMode(0o555, disk.trash)
    let result = disk.cleanUp(disk.receipts())
    setMode(0o755, disk.trash)
    t.check(result.deleted.isEmpty && result.failure != nil && disk.names == names && names.map(disk.contents) == before,
            "записей \(disk.names.count) из 4, байт в байт; ошибка сообщена \(result.failure != nil)")
}

private func cleanupFirstFailure(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: из двух ошибок сообщается первая")
    let names = (1...5).map { disk.add($0) }
    for name in names.prefix(2) { setMode(0o555, disk.folder(name)) }
    let failure = disk.cleanUp(disk.receipts()).failure ?? ""
    for name in names.prefix(2) { setMode(0o755, disk.folder(name)) }
    // Текст системы зависит от языка, но имя папки в нём есть всегда.
    t.check(failure.contains(names[0]) && !failure.contains(names[1]) && disk.names == names,
            "не переносятся \(names[0]) и \(names[1]), ошибка «\(failure)»")
}

private func cleanupLateMessages(_ t: TestRunner, _ disk: Disk) {
    t.section("Удаление с часов: поздние сообщения об удалённой записи")
    let names = (1...4).map { disk.add($0) }
    let receipts = disk.receipts()
    _ = Transfer.applyReceipts(receipts, sessionsRoot: disk.sessions)
    t.check(Transfer.sessionFolderExists(names[0], in: disk.sessions), "до удаления папка есть")
    _ = disk.cleanUp(receipts)
    let late = Transfer.applyReceipts(receipts, sessionsRoot: disk.sessions)
    t.check(late.confirmed.isEmpty && late.failure == nil,
            "то же подтверждение после удаления: новых отметок \(late.confirmed.count), ошибка \(late.failure ?? "нет")")
    t.check(!Transfer.sessionFolderExists(names[0], in: disk.sessions) && disk.names == Array(names.suffix(3)),
            "папка не появилась заново, к отправке её нет: записей \(disk.names.count)")
}
