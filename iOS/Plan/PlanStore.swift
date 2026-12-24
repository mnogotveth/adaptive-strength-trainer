// Владелец анкеты, программы и журнала изменений плана на iPhone: читает и пишет три файла,
// помнит текст проблемы.
// Проверка документов и JSON в Shared/Plan (покрыты самотестом), здесь только порядок действий.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Foundation
import Observation

@MainActor
@Observable
final class PlanStore {
    private(set) var profile: UserProfile?
    private(set) var program: TrainingProgram?
    /// Что приложение меняло в программе само. nil до первого учёта записей.
    private var updates: PlanUpdateJournal?
    /// Что показать пользователю: файл не читается или не записался.
    var problem: String?
    private(set) var isLoaded = false

    /// nil: данные только в памяти (демонстрационный режим).
    private let folder: URL?
    /// Нечитаемые файлы, которые не удалось убрать в сторону. Записывать поверх них нельзя.
    private var stuck: Set<URL> = []

    /// Application Support, а не Documents: та папка видна в «Файлах», а это личные данные.
    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    init(folder: URL?) {
        self.folder = folder
    }

    /// Чтение при первом показе экрана, а не при создании: приложение могут запустить в фоне
    /// ради файла с часов, когда телефон после перезагрузки ещё заперт и файлы не читаются.
    /// Тогда целая программа была бы принята за битую.
    func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true
        guard let folder else { return }
        profile = read(UserProfile.self, at: Self.profileURL(folder), what: "Анкета")
        program = read(TrainingProgram.self, at: Self.programURL(folder), what: "Программа")
        updates = read(PlanUpdateJournal.self, at: Self.updatesURL(folder), what: "История изменений плана")
    }

    /// Первый запуск: сначала программа, потом анкета. Если запись оборвётся посередине,
    /// анкеты не будет, и она просто откроется снова, уже без шага программы.
    /// - Parameter program: nil, если программа уцелела: её файл тогда не трогается.
    func start(profile: UserProfile, program: TrainingProgram?) {
        if let program {
            guard saveProgram(program) else { return }
        }
        saveProfile(profile)
    }

    @discardableResult
    func saveProfile(_ new: UserProfile) -> Bool {
        guard write(new, to: folder.map(Self.profileURL), what: "Анкета") else { return false }
        profile = new
        return true
    }

    @discardableResult
    func saveProgram(_ new: TrainingProgram) -> Bool {
        guard write(new, to: folder.map(Self.programURL), what: "Программа") else { return false }
        program = new
        return true
    }

    /// Ручной выбор дня: круг начинается с него и с этого момента.
    func chooseDay(_ day: TrainingDay, now: Date) {
        guard var changed = program else { return }
        changed.cycleStart = CycleStart(dayID: day.id, date: now)
        saveProgram(changed)
    }

    /// Правка дня или новый день (id которого в программе ещё нет).
    @discardableResult
    func saveDay(_ day: TrainingDay) -> Bool {
        guard var changed = program else { return false }
        changed.saveDay(day)
        return saveProgram(changed)
    }

    @discardableResult
    func deleteDay(id: UUID) -> Bool {
        guard var changed = program else { return false }
        changed.days.removeAll { $0.id == id }
        return saveProgram(changed)
    }

    // MARK: - Свои упражнения. Правила в Shared/Plan/CustomExercises.swift, здесь только запись.

    /// Каждая функция возвращает причину, по которой правка не записана, или nil.
    func addExercise(_ exercise: TrainingExercise) -> String? { edit { $0.addExercise(exercise) } }

    func updateExercise(_ exercise: TrainingExercise) -> String? { edit { $0.updateExercise(exercise) } }

    func removeExercise(code: String) -> String? { edit { $0.removeExercise(code: code) } }

    func restoreExercise(code: String) -> String? { edit { $0.restoreExercise(code: code) } }

    private func edit(_ change: (inout TrainingProgram) -> String?) -> String? {
        guard var changed = program else { return "Программы ещё нет" }
        if let reason = change(&changed) { return reason }
        return saveProgram(changed) ? nil : problem ?? "Программа не сохранена"
    }

    // MARK: - План после тренировки. Правила в Shared/Plan/PlanUpdate.swift, здесь только запись.

    /// Блок «План обновлён» или nil.
    var planUpdate: PlanUpdateSummary? {
        guard let program, let updates else { return nil }
        return PlanUpdateSummary(updates.changes, in: program)
    }

    /// Учесть новые записи. Повторный вызов с теми же записями ничего не меняет и не пишет.
    func applyRecords(_ records: [Recording.SessionOverview], now: Date) {
        guard let program else { return }
        save(PlanUpdate.apply(records, to: program, journal: updates, now: now))
    }

    /// «Вернуть»: прежние числа на месте.
    func revertPlanUpdate() {
        guard let program, let updates else { return }
        save(PlanUpdate.revert(program, journal: updates))
    }

    /// «Понятно»: план остаётся новым, блок уходит.
    func dismissPlanUpdate() {
        guard let program, var updates else { return }
        updates.changes = []
        save(PlanUpdate(program: program, journal: updates))
    }

    private func save(_ update: PlanUpdate) {
        guard let program else { return }
        update.save(over: program, journal: updates) { new in
            guard write(new, to: folder.map(Self.programURL), what: "Программа", clearsProblem: false) else { return false }
            self.program = new
            return true
        } saveJournal: { new in
            guard write(new, to: folder.map(Self.updatesURL), what: "История изменений плана", clearsProblem: false) else { return false }
            updates = new
            return true
        }
    }

    // MARK: - Файлы

    private nonisolated static func profileURL(_ folder: URL) -> URL { folder.appendingPathComponent("profile.json") }
    private nonisolated static func programURL(_ folder: URL) -> URL { folder.appendingPathComponent("program.json") }
    private nonisolated static func updatesURL(_ folder: URL) -> URL { folder.appendingPathComponent("plan_updates.json") }

    private func read<T: PlanDocument>(_ type: T.Type, at url: URL, what: String) -> T? {
        switch PlanJSON.load(type, at: url) {
        case .missing:
            return nil
        case .loaded(let document):
            return document
        case .unreadable(let error):
            do {
                let copy = try PlanJSON.setAsideBroken(at: url)
                report("\(what) не читается: \(error.userText). Файл сохранён как \(copy.lastPathComponent).")
            } catch {
                stuck.insert(url)
                report("\(what) не читается, и отложить файл не удалось: \(error.localizedDescription)")
            }
            return nil
        }
    }

    /// true, только если документ действительно на диске (или хранилище в памяти).
    /// - Parameter clearsProblem: false у записи, которую начал не человек: она не должна
    ///   стереть сообщение, которого он ещё не видел.
    private func write<T: PlanDocument>(_ document: T, to url: URL?, what: String, clearsProblem: Bool = true) -> Bool {
        guard let url else { return true }
        do {
            if stuck.contains(url) {
                _ = try PlanJSON.setAsideBroken(at: url)
                stuck.remove(url)
            }
            try PlanJSON.save(document, to: url)
            if clearsProblem { problem = nil }
            return true
        } catch {
            let reason = (error as? PlanJSON.FormatError)?.userText ?? error.localizedDescription
            problem = "\(what) не сохранена: \(reason)"
            return false
        }
    }

    /// Не читаться могут оба файла: сообщения складываются, а не затирают друг друга.
    private func report(_ text: String) {
        problem = [problem, text].compactMap { $0 }.joined(separator: "\n")
    }

    #if DEBUG
    /// Демонстрационный режим: готовые данные, на диск ничего не пишется.
    init(demoProfile: UserProfile?, program: TrainingProgram?) {
        folder = nil
        profile = demoProfile
        self.program = program
        isLoaded = true
    }
    #endif
}
