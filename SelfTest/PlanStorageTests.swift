import Foundation

// Проверки JSON и файлов анкеты, программы и задания.

private let base = Date(timeIntervalSince1970: 1_768_204_800)

private let profile = UserProfile(heightCm: 180, bodyWeightKg: 82.5, birthYear: 2003, sex: .notSpecified,
                                  experience: .intermediate, goal: .strength)

/// Идентификаторы заданы, чтобы сравнить с образцом, написанным руками.
private let dayID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
private let exerciseID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

private let program = TrainingProgram(
    days: [TrainingDay(id: dayID, title: "День А", exercises: [
        PlannedExercise(id: exerciseID, exercise: .benchPress, sets: 3, reps: 4,
                        targetReserve: .oneOrTwo, planWeightKg: 62.5),
    ])],
    cycleStart: CycleStart(dayID: dayID, date: base))

private let assignment = DayAssignment(
    createdAt: base, dayID: dayID, dayTitle: "День А", readinessZone: "yellow", readinessMultiplier: 0.75,
    exercises: [AssignedExercise(exercise: .benchPress, sets: 3, reps: 4, targetReserve: .oneOrTwo,
                                 planWeightKg: 62.5, weightKg: 47.5)])

// Образцы написаны руками по постановке, а не получены из encode: переименованный ключ
// прошёл бы проверку «туда и обратно», но не прочитал бы старые файлы пользователя.
private let profileSample = """
{"format_version": 1, "height_cm": 180, "body_weight_kg": 82.5, "birth_year": 2003,
 "sex": "not_specified", "experience": "intermediate", "goal": "strength"}
"""
private let programSample = """
{"format_version": 1, "days": [{"id": "11111111-1111-1111-1111-111111111111", "title": "День А", "exercises": [
  {"id": "22222222-2222-2222-2222-222222222222", "exercise": "benchPress", "sets": 3, "reps": 4,
   "target_reserve": "1-2", "plan_weight_kg": 62.5}]}],
 "cycle_start": {"day_id": "11111111-1111-1111-1111-111111111111", "date": 1768204800}}
"""
private let assignmentSample = """
{"format_version": 1, "created_at": 1768204800, "day_id": "11111111-1111-1111-1111-111111111111",
 "day_title": "День А", "readiness_zone": "yellow", "readiness_multiplier": 0.75, "exercises": [
  {"exercise": "benchPress", "sets": 3, "reps": 4, "target_reserve": "1-2",
   "plan_weight_kg": 62.5, "weight_kg": 47.5}]}
"""

func runPlanStorageTests(_ t: TestRunner) {
    jsonTests(t)
    do {
        try fileTests(t)
        try setupTests(t)
    } catch {
        t.check(false, "файлы: неожиданная ошибка \(error)")
    }
}

private func formatError(_ body: () throws -> Void) -> PlanJSON.FormatError? {
    do { try body() } catch { return error as? PlanJSON.FormatError }
    return nil
}

private func jsonTests(_ t: TestRunner) {
    t.section("JSON анкеты, программы и задания")

    func roundTrip<T: PlanDocument>(_ document: T, _ sample: String, _ name: String) {
        do {
            let data = try PlanJSON.encode(document)
            t.check(try PlanJSON.decode(T.self, from: data) == document, "\(name): туда и обратно")
            t.check(String(decoding: data, as: UTF8.self).contains("\"format_version\" : 1"), "\(name): версия в тексте")
            t.check(try PlanJSON.decode(T.self, from: Data(sample.utf8)) == document, "\(name): образец, написанный руками")
        } catch {
            t.check(false, "\(name): неожиданная ошибка \(error)")
        }
    }
    roundTrip(profile, profileSample, "анкета")
    roundTrip(program, programSample, "программа")
    roundTrip(assignment, assignmentSample, "задание")

    let texts = [try? PlanJSON.encode(program), try? PlanJSON.encode(assignment)]
        .map { String(decoding: $0 ?? Data(), as: UTF8.self) }
    t.check(texts.allSatisfy { $0.contains("\"target_reserve\" : \"1-2\"") && !$0.contains("\"target_reserve\" : 1") },
            "запас пишется строкой «1-2», а не числом 1")
    let codes = ReserveMark.allCases.map { mark in
        (try? JSONEncoder().encode([mark])).map { String(decoding: $0, as: UTF8.self) }
    }
    t.check(codes == ["[\"0\"]", "[\"1-2\"]", "[\"3+\"]"], "коды запаса 0, 1-2, 3+")

    let future = Data("{\"format_version\": 3, \"something_new\": true}".utf8)
    t.check(formatError { _ = try PlanJSON.decode(TrainingProgram.self, from: future) }
            == .unsupportedVersion(found: 3, supported: 2), "версия 3 с незнакомыми полями: ошибка версии")
    // Версия 3 с полностью знакомыми полями: ловит разбор без проверки версии.
    let familiar = Data(programSample.replacingOccurrences(of: "\"format_version\": 1", with: "\"format_version\": 3").utf8)
    t.check(formatError { _ = try PlanJSON.decode(TrainingProgram.self, from: familiar) }
            == .unsupportedVersion(found: 3, supported: 2), "версия 3 со знакомыми полями: ошибка версии")

    func isInvalid(_ text: String) -> Bool {
        if case .invalid = formatError({ _ = try PlanJSON.decode(TrainingProgram.self, from: Data(text.utf8)) }) { true } else { false }
    }
    if case .notJSON = formatError({ _ = try PlanJSON.decode(TrainingProgram.self, from: Data("не json".utf8)) }) {
        t.check(true, "мусор: notJSON")
    } else {
        t.check(false, "мусор: notJSON")
    }
    t.check(isInvalid("{\"days\": []}"), "нет версии: ошибка")
    t.check(isInvalid(programSample.replacingOccurrences(of: "benchPress", with: "pullUp")), "неизвестное упражнение: ошибка")
    t.check(isInvalid(programSample.replacingOccurrences(of: "\"1-2\"", with: "1")), "запас числом: ошибка")
    t.check(isInvalid(programSample.replacingOccurrences(of: "62.5", with: "61")), "вес не на сетке: ошибка")
    var broken = program
    broken.days[0].exercises[0].planWeightKg = .nan
    t.check(formatError { _ = try PlanJSON.encode(broken) } != nil, "NaN не кодируется")
}

private func fileTests(_ t: TestRunner) throws {
    t.section("Файлы анкеты и программы")
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)", isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    // Вложенной папки ещё нет: запись обязана создать её сама.
    let url = root.appendingPathComponent("Support/program.json")

    t.check(PlanJSON.load(TrainingProgram.self, at: url) == .missing, "файла нет: missing")
    try PlanJSON.save(program, to: url)
    t.check(PlanJSON.load(TrainingProgram.self, at: url) == .loaded(program), "записан и прочитан")
    var second = program
    second.days[0].title = "Другой"
    try PlanJSON.save(second, to: url)
    t.check(PlanJSON.load(TrainingProgram.self, at: url) == .loaded(second), "повторная запись заменяет")

    var wrong = program
    wrong.days = []
    t.check(formatError { try PlanJSON.save(wrong, to: url) } != nil
            && PlanJSON.load(TrainingProgram.self, at: url) == .loaded(second), "неверная программа не записана, прежний файл цел")

    let garbage = Data("{\"format_version\": 1, \"days\"".utf8)
    try garbage.write(to: url)
    if case .unreadable = PlanJSON.load(TrainingProgram.self, at: url) {
        t.check(try Data(contentsOf: url) == garbage, "битый файл: unreadable, байты не изменены")
    } else {
        t.check(false, "битый файл: unreadable")
    }
    let aside = try PlanJSON.setAsideBroken(at: url)
    t.check(aside.lastPathComponent == "program.broken.json", "копия называется \(aside.lastPathComponent)")
    t.check(try Data(contentsOf: aside) == garbage && !manager.fileExists(atPath: url.path), "байты сохранены, место свободно")
    let garbage2 = Data("второй мусор".utf8)
    try garbage2.write(to: url)
    _ = try PlanJSON.setAsideBroken(at: url)
    t.check(try Data(contentsOf: aside) == garbage2, "старая копия заменена")
    t.check((try? PlanJSON.setAsideBroken(at: url)) == nil && manager.fileExists(atPath: aside.path),
            "переносить нечего: ошибка, прежняя копия цела")
    // Папка вместо файла: прочитать нельзя, но это не «файла нет».
    try manager.createDirectory(at: url, withIntermediateDirectories: true)
    if case .unreadable = PlanJSON.load(TrainingProgram.self, at: url) {
        t.check(true, "ошибка чтения: unreadable, а не missing")
    } else {
        t.check(false, "ошибка чтения: unreadable, а не missing")
    }
}

/// Что спрашивать, если пропал один из файлов. Порядок записи держит PlanStore в iOS/,
/// самотест его не видит, поэтому здесь проверяется решение, по которому он работает.
private func setupTests(_ t: TestRunner) throws {
    t.section("Чего не хватает: анкеты, программы или обеих")
    t.check(PlanSetup.missing(profile: profile, program: program) == nil, "всё на месте: анкета не открывается")
    t.check(PlanSetup.both.steps == [.about, .experience, .program] && PlanSetup.both.firstStep == .about,
            "ничего нет: три шага с первого")
    t.check(PlanSetup.program.steps == [.about, .experience, .program] && PlanSetup.program.firstStep == .program,
            "нет программы: сразу её шаг")

    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent("plan-\(UUID().uuidString)", isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    let profileURL = root.appendingPathComponent("profile.json")
    let programURL = root.appendingPathComponent("program.json")
    func missing() -> PlanSetup? {
        func document<T: PlanDocument>(_ type: T.Type, _ url: URL) -> T? {
            if case .loaded(let document) = PlanJSON.load(type, at: url) { document } else { nil }
        }
        return PlanSetup.missing(profile: document(UserProfile.self, profileURL),
                                 program: document(TrainingProgram.self, programURL))
    }
    t.check(missing() == .both, "пустая папка: нужно всё")

    // Свою программу нельзя потерять из-за чужого файла анкеты.
    try PlanJSON.save(program, to: programURL)
    t.check(missing() == .profile, "запись оборвалась после программы: нужна только анкета")
    try Data("{\"format_version\": 2}".utf8).write(to: profileURL)
    let setup = missing()
    t.check(setup == .profile, "анкета не читается, программа цела: нужна только анкета")
    t.check(setup?.steps == [.about, .experience] && setup?.firstStep == .about,
            "шага программы нет, заменить её нечем")

    try PlanJSON.save(profile, to: profileURL)
    t.check(missing() == nil, "анкета записана: всё на месте")
    try Data("мусор".utf8).write(to: programURL)
    t.check(missing() == .program, "программа не читается, анкета цела: нужна только программа")
}
