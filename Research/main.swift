import Foundation

// Расчёты по записям тренировок на Mac. Запуск: scripts/research.sh ПАПКА [КУДА] или --demo.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

/// Настоящий путь: ссылки раскрыты у всей уже существующей части.
func resolved(_ path: String) -> [String] {
    var url = URL(fileURLWithPath: path).standardizedFileURL
    var tail: [String] = []
    while url.path != "/" && !FileManager.default.fileExists(atPath: url.path) {
        tail.insert(url.lastPathComponent, at: 0)
        url.deleteLastPathComponent()
    }
    return (url.resolvingSymlinksInPath().pathComponents + tail).map { $0.lowercased() }
}

// Аргументы: --demo КУДА или ПАПКА КУДА (папку отчёта по умолчанию подставляет скрипт).
let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count == 2 else { fail("Запуск: research.sh ПАПКА [КУДА] или research.sh --demo") }
let synthetic = arguments[0] == "--demo"
let output = URL(fileURLWithPath: arguments[1])
let dataset: ResearchDataset
if synthetic {
    dataset = ResearchSynthetic.demoDataset()
} else {
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: arguments[0], isDirectory: &isFolder), isFolder.boolValue else {
        fail("Нет такой папки: \(arguments[0])")
    }
    // Отчёт внутри данных читался бы при следующем запуске как запись: в нём есть sets.csv.
    let data = resolved(arguments[0])
    guard !resolved(arguments[1]).starts(with: data) else { fail("Папка отчёта не может лежать внутри папки данных") }
    dataset = ResearchData.load(root: URL(fileURLWithPath: arguments[0]))
}

let results = ResearchResults(dataset)
let version = ProcessInfo.processInfo.environment["RESEARCH_VERSION"] ?? "неизвестна"
do {
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    for (name, text) in [("report.md", ResearchReport.markdown(results, version: version, synthetic: synthetic)),
                         ("sets.csv", ResearchReport.setsCSV(results)),
                         ("workouts.csv", ResearchReport.workoutsCSV(results))] {
        try Data(text.utf8).write(to: output.appendingPathComponent(name))
    }
} catch {
    FileHandle.standardError.write(Data("Не удалось записать отчёт: \(error)\n".utf8))
    exit(1)
}
print("Отчёт: \(output.appendingPathComponent("report.md").path)")
