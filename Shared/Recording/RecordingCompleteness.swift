import Foundation

// Проверка полноты сеанса на iPhone.
//
// Часы передают файлы через WCSession.transferFile по одному, и документация
// ничего не обещает о порядке доставки. Поэтому полнота проверяется не по
// порядку, а по списку файлов в meta.json: каждый ли файл пришёл и совпал ли
// его размер в байтах. Если meta.json ещё не пришёл, проверять нечем: это
// состояние решает код iPhone, функция требует Meta.

extension Recording {
    struct CompletenessReport: Equatable, Sendable {
        struct SizeMismatch: Equatable, Sendable {
            var name: String
            var expectedBytes: Int
            var actualBytes: Int
        }

        /// Файлы из meta.files, которых нет (в порядке meta.files).
        var missing: [String]
        /// Файлы, размер которых не равен записанному (в порядке meta.files).
        var sizeMismatches: [SizeMismatch]
        /// Полученные файлы, которых нет в meta.files, кроме самого meta.json
        /// (по алфавиту). На полноту не влияют.
        var unexpected: [String]

        var isComplete: Bool { missing.isEmpty && sizeMismatches.isEmpty }

        /// Текст для экрана iPhone, части через «; ».
        var summaryText: String {
            var parts: [String] = []
            if isComplete {
                parts.append("полный")
            }
            if !missing.isEmpty {
                parts.append("не хватает: " + missing.joined(separator: ", "))
            }
            if !sizeMismatches.isEmpty {
                let items = sizeMismatches.map {
                    "\($0.name) (ожидалось \($0.expectedBytes) байт, получено \($0.actualBytes))"
                }
                parts.append("размер не совпал: " + items.joined(separator: ", "))
            }
            if !unexpected.isEmpty {
                parts.append("лишние: " + unexpected.joined(separator: ", "))
            }
            return parts.joined(separator: "; ")
        }
    }

    /// - Parameter receivedFiles: имя файла и его размер в байтах из папки
    ///   сеанса на iPhone.
    static func checkCompleteness(meta: Meta, receivedFiles: [String: Int]) -> CompletenessReport {
        var missing: [String] = []
        var mismatches: [CompletenessReport.SizeMismatch] = []
        for file in meta.files {
            guard let actual = receivedFiles[file.name] else {
                missing.append(file.name)
                continue
            }
            // Размер ловит файл, который пришёл обрезанным или от другого
            // сеанса с тем же именем.
            if actual != file.bytes {
                mismatches.append(.init(name: file.name, expectedBytes: file.bytes, actualBytes: actual))
            }
        }
        let expectedNames = Set(meta.files.map(\.name))
        let unexpected = receivedFiles.keys
            .filter { !expectedNames.contains($0) && $0 != FileName.meta }
            .sorted()
        return CompletenessReport(missing: missing, sizeMismatches: mismatches, unexpected: unexpected)
    }
}
