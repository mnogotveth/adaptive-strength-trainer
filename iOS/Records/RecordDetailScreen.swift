// Экран одной записи: что в ней, дошла ли целиком, отправка на Mac, удаление.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct RecordDetailScreen: View {
    let folderName: String

    @EnvironmentObject private var store: RecordsStore
    @Environment(PlanStore.self) private var plan
    @Environment(\.dismiss) private var dismiss
    @State private var archive: ArchiveState = .idle
    @State private var confirmDelete = false
    @State private var showsDetails = false

    /// Архив строится по нажатию, в два шага: сначала «Подготовить архив»,
    /// потом появляется «Отправить на Mac». Так видно, что происходит, а
    /// поведение ленивой передачи без устройства не проверить.
    private enum ArchiveState: Equatable {
        case idle
        case preparing
        case ready(URL)
        case failed(String)
    }

    var body: some View {
        // Сводка берётся из хранилища каждый раз: пока экран открыт, могут
        // прийти остальные файлы сеанса.
        if let record = store.record(named: folderName) {
            ScrollView {
                VStack(alignment: .leading, spacing: 40) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: RecordText.start(record))
                            .font(.title2.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: RecordText.volume(record))
                            .foregroundStyle(Theme.secondaryText)
                        if let warning = RecordText.warning(record) {
                            ProblemText(warning)
                                .padding(.top, 8)
                        }
                    }
                    if let sets = record.sets {
                        // Подходы одного упражнения вместе: рядом видно, как менялись повторения.
                        ForEach(record.exercises, id: \.self) { code in
                            SetsSection(code: code, rows: sets.filter { $0.exercise == code }, plans: record.plans)
                        }
                    }
                    archiveSection(record)
                    // Для исследования и разбора сбоев, а не для человека после тренировки.
                    DisclosureGroup("Технические подробности", isExpanded: $showsDetails) {
                        VStack(alignment: .leading, spacing: 12) { technical(record) }
                            .padding(.top, 12)
                    }
                    // Обычный цвет вместо системного красного: красный занят зоной
                    // готовности. Удаление всё равно спрашивает подтверждение.
                    Button {
                        confirmDelete = true
                    } label: {
                        Label("Удалить запись", systemImage: "trash")
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .fitsScreenWidth()
            }
            .defaultScrollAnchor(demoAnchor)
            .background(Theme.background)
            #if DEBUG
            .onAppear { showsDetails = DemoProgress.current?.showsDetails ?? false }
            #endif
            .navigationTitle("Запись")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Удалить запись с iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    store.delete(folderName: folderName)
                    dismiss()
                }
            } message: {
                Text("С часов она повторно не придёт. Часы хранят 3 последние тренировки, более старые удаляют после передачи на iPhone.")
            }
        } else {
            ContentUnavailableView("Записи нет", systemImage: "tray",
                                   description: Text("Запись удалена с iPhone."))
        }
    }

    @ViewBuilder
    private func technical(_ record: Recording.SessionOverview) -> some View {
        row("Состояние", RecordText.status(record))
        row("Частота замеров", RecordText.rate(record))
        row("Заряд часов", RecordText.battery(record))
        row("Папка", record.folderName)
        ForEach(record.problems, id: \.self) { ProblemText($0) }
        ForEach(record.sets ?? [], id: \.setNumber) { set in
            Text(verbatim: RecordText.set(set, plan.program))
                .font(.footnote)
        }
        row("Файлы, всего", RecordText.bytes(record.totalBytes))
        ForEach(record.files.keys.sorted(), id: \.self) { name in
            row(name, RecordText.bytes(record.files[name] ?? 0))
        }
    }

    private func archiveSection(_ record: Recording.SessionOverview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Отправка на Mac")
            switch archive {
            case .idle:
                prepareButton
            case .preparing:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Готовим архив. Для часа записи это может занять время.")
                }
                .frame(minHeight: Theme.buttonHeight)
            case .ready(let url):
                ShareLink(item: url) {
                    Label("Отправить на Mac", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PrimaryButtonStyle())
            case .failed(let text):
                ProblemText("Архив не получился: \(text)")
                prepareButton
            }
            Text(verbatim: (record.removedMotionBytes == nil ? "" : "Движение этой тренировки удалено с iPhone, в архиве его не будет. ")
                + "Архив удобно отправить через AirDrop. Запасной путь: приложение «Файлы», «На iPhone», «Тренер», папка Sessions.")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var prepareButton: some View {
        Button("Подготовить архив") { prepareArchive() }
            .buttonStyle(PrimaryButtonStyle())
    }

    private var demoAnchor: UnitPoint? {
        #if DEBUG
        DemoMode.current?.anchor
        #else
        nil
        #endif
    }

    private func prepareArchive() {
        archive = .preparing
        let folder = RecordsStore.folderURL(folderName)
        Task {
            // Архив десятков мегабайт строится не на главном потоке.
            let result = await Task.detached {
                Result { try RecordsStore.makeArchive(of: folder) }
            }.value
            switch result {
            case .success(let url): archive = .ready(url)
            case .failure(let error): archive = .failed(error.localizedDescription)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        AdaptiveRow {
            Text(verbatim: title)
        } trailing: {
            Text(verbatim: value)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .font(.footnote)
    }
}

/// Подходы одного упражнения: номер, вес × повторения, запас.
private struct SetsSection: View {
    let code: String
    let rows: [Recording.SetRow]
    let plans: [Int: Recording.SetPlan]
    @Environment(PlanStore.self) private var plan

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle(title: RecordText.exerciseName(code, plan.program))
            VStack(spacing: 0) {
                ForEach(rows, id: \.setNumber) { SetLine(row: $0, plan: plans[$0.setNumber]) }
            }
        }
    }
}

private struct SetLine: View {
    let row: Recording.SetRow
    let plan: Recording.SetPlan?
    @Environment(PlanStore.self) private var store

    private var weight: WeightDisplay? { row.weightKg.map { RecordText.weight($0, of: row.exercise, store.program) } }

    var body: some View {
        AdaptiveRow {
            // Не влезло в строку («102,5 кг × 12» самым крупным шрифтом): в столбик, а не перенос цифр.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) { numbers }
                VStack(alignment: .leading, spacing: 0) { numbers }
            }
        } trailing: {
            Text(verbatim: note)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    @ViewBuilder
    private var numbers: some View {
        if let weight {
            Text(verbatim: weight.value)
                .font(.title2.weight(.semibold).monospacedDigit())
            if let unit = weight.unit {
                Text(verbatim: unit)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        Text(verbatim: "× \(row.repsActual.map { String($0) } ?? RecordText.dash)")
            .font(.title2.weight(.semibold).monospacedDigit())
    }

    /// Что отличает подход от остальных, и отметка запаса.
    private var note: String { ProgressText.setNote(row, plan: plan) }

    private var spoken: String {
        [
            "Подход \(row.setNumber)",
            weight?.spoken ?? "вес не указан",
            row.repsActual.map { "\($0) \(PlanText.plural($0, "повторение", "повторения", "повторений"))" }
                ?? "повторения не отмечены",
            note,
        ].joined(separator: ", ")
    }
}
