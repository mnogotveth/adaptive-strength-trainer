import Foundation

// Передача задания на часы и выбор того, что показать на старте.

func runAssignmentTransferTests(_ t: TestRunner) {
    assignmentContextTests(t)
    assignmentOutboxTests(t)
    assignmentStatusTests(t)
    nextAssignmentTests(t)
}

/// Присед 80 по плану, 60 сегодня: жёлтая зона, 80 · 0,75 = 60 ровно.
private func sample(createdAt: Date) -> DayAssignment {
    DayAssignment(createdAt: createdAt, dayID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
                  dayTitle: "День А", readinessZone: "yellow", readinessMultiplier: 0.75,
                  exercises: [AssignedExercise(exercise: .squat, sets: 3, reps: 8, targetReserve: .oneOrTwo,
                                               planWeightKg: 80, weightKg: 60)])
}

private var moscow: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}

private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    moscow.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

private func assignmentContextTests(_ t: TestRunner) {
    t.section("Задание на часы: словарь контекста")
    let assignment = sample(createdAt: at(12, 9))
    do {
        let context = try Transfer.assignmentContext(assignment, sentAt: at(12, 10))
        t.check(context.keys.sorted() == ["assignment", "sent_at"], "ключи словаря: \(context.keys.sorted())")
        // Равный словарь система не передаёт (найдено на паре симуляторов).
        let again = try Transfer.assignmentContext(assignment, sentAt: at(12, 11))
        t.check(!NSDictionary(dictionary: context).isEqual(to: again), "то же задание ещё раз: словарь другой, система его передаст")
        t.check(Transfer.parseAssignmentContext(context) == .assignment(assignment), "туда и обратно: задание то же")

        // Условие WCSession: только типы списка свойств. Проверяется настоящей сериализацией.
        let plist = try PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        let back = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any] ?? [:]
        t.check(Transfer.parseAssignmentContext(back) == .assignment(assignment),
                "словарь переживает PropertyListSerialization, размер \(plist.count) байт")

        let json = String(decoding: context["assignment"] as? Data ?? Data(), as: UTF8.self)
        let version3 = json.replacingOccurrences(of: "\"format_version\" : 1", with: "\"format_version\" : 3")
        t.check(version3 != json, "данные: версия в тексте действительно заменена на 3")
        t.check(Transfer.parseAssignmentContext(["assignment": Data(version3.utf8)])
                    == .unreadable(.unsupportedVersion(found: 3, supported: 2)), "версия 3: «не читается», а не «нет задания»")
    } catch {
        t.check(false, "сборка словаря прервана ошибкой: \(error)")
    }
    t.check(Transfer.parseAssignmentContext([:]) == .none, "пустой словарь: задания нет")
    t.check(Transfer.parseAssignmentContext(["other": Data()]) == .none, "чужой ключ: задания нет")
    func isUnreadable(_ value: Any) -> Bool {
        if case .unreadable = Transfer.parseAssignmentContext(["assignment": value]) { true } else { false }
    }
    t.check(isUnreadable("текст"), "значение не Data: не читается")
    t.check(isUnreadable(Data("мусор".utf8)), "мусор вместо JSON: не читается")
    var broken = assignment
    broken.exercises = []
    t.check((try? Transfer.assignmentContext(broken, sentAt: at(12, 10))) == nil, "неверное задание (без упражнений) не отправляется")
}

private func assignmentOutboxTests(_ t: TestRunner) {
    t.section("Задание на часы: передавать ли и что показать")
    let morning = sample(createdAt: at(12, 9))
    let later = sample(createdAt: at(12, 18))
    let noApp = AssignmentOutbox.Step.refuse("на часах нет приложения «Тренер»")
    func step(_ box: inout AssignmentOutbox, _ link: WatchLink) -> AssignmentOutbox.Step {
        box.nextStep(link: link, calendar: moscow)
    }
    /// Утреннее задание передано.
    func sentBox() -> AssignmentOutbox {
        var box = AssignmentOutbox(pending: morning)
        box.markSent(morning)
        return box
    }

    var empty = AssignmentOutbox()
    t.check(step(&empty, .ready) == .wait, "задания нет: ждём")
    var box = AssignmentOutbox(pending: morning)
    t.check(step(&box, .inactive) == .wait, "связь не активирована: ждём, задание не потеряно")
    t.check(step(&box, .ready) == .send(morning), "связь появилась: передаём")
    t.check(step(&box, .ready) == .send(morning), "система не приняла (отметки нет): следующая попытка передаёт снова")
    box.markSent(morning)
    box.pending = later
    t.check(step(&box, .ready) == .alreadySent, "то же содержание в тот же день: второй раз не передаём")
    box.pending = sample(createdAt: at(13, 9))
    t.check(step(&box, .ready) == .send(sample(createdAt: at(13, 9))), "то же содержание на следующий день: передаём")
    var changed = later
    changed.exercises[0].weightKg = 57.5
    box.pending = changed
    t.check(step(&box, .ready) == .send(changed), "другой вес в тот же день: передаём")

    var removed = sentBox()
    t.check(step(&removed, .appNotInstalled) == noApp, "передано, потом приложение с часов удалили: отказ с причиной, а не «передаётся»")
    t.check(step(&removed, .ready) == .send(morning), "приложение поставили снова: то же задание передаётся ещё раз")
    var unpaired = sentBox()
    t.check(step(&unpaired, .notPaired) == .refuse("часы не подключены к этому iPhone"), "часы отвязали: отказ с причиной")
    t.check(step(&unpaired, .ready) == .send(morning), "часы связали снова: передаём")
    var inactive = sentBox()
    t.check(step(&inactive, .inactive) == .wait && step(&inactive, .ready) == .send(morning), "сеанс связи закрылся и открылся: передаём")
    var reinstalled = sentBox()
    reinstalled.watchChanged()
    t.check(step(&reinstalled, .ready) == .send(morning),
            "переустановили между двумя проверками, отказа не было: по сигналу о смене состояния передаём")

    // Красная зона: совет отдохнуть, даже когда вес не изменился (пустой гриф легче не станет).
    var red = morning
    red.readinessZone = ReadinessZone.red.code
    red.exercises = red.exercises.map { item in
        var item = item
        item.weightKg = item.planWeightKg
        return item
    }
    t.check(red.advisesRest && !red.isLightened && red.dayNote == "Сегодня лучше отдохнуть",
            "красная зона с неизменным весом: пометка «\(red.dayNote ?? "нет")»")
    t.check(!red.withoutReadiness.advisesRest && red.withoutReadiness.dayNote == nil,
            "вчерашняя красная зона сегодня отдыхать не советует")
    t.check(!morning.advisesRest && morning.dayNote == "Облегчённый день" && morning.withoutReadiness.dayNote == nil,
            "сниженный вес без красной зоны: «Облегчённый день», плановый вес: пометки нет")
    t.check(morning.isLightened && !morning.withoutReadiness.isLightened, "«Облегчённый день»: 60 при плане 80 да, 80 при плане 80 нет")
}

private func assignmentStatusTests(_ t: TestRunner) {
    t.section("Задание на часах: сегодняшнее, вчерашнее, использованное")
    func status(_ assignment: DayAssignment?, used: Date? = nil, usedDay: UUID? = nil, now: Date) -> AssignmentStatus {
        let mark = used.map { UsedAssignment(dayID: usedDay ?? sample(createdAt: now).dayID, date: $0) }
        return .resolve(assignment, used: mark, now: now, calendar: moscow)
    }
    let morning = sample(createdAt: at(12, 9))

    t.check(status(nil, used: at(12, 10), now: at(12, 18)) == .none, "задания нет: none, даже если есть отметка")
    t.check(status(morning, now: at(12, 18)) == .today(morning), "создано сегодня в 9:00, сейчас 18:00: today с весом 60")

    let late = sample(createdAt: at(12, 23, 59))
    if case .outdated(let shown) = status(late, now: at(13, 0, 1)) {
        let item = shown.exercises[0]
        t.check(item.weightKg == 80 && item.planWeightKg == 80 && shown.readinessZone == nil && shown.readinessMultiplier == 1,
                "создано 23:59, сейчас 00:01: outdated, вес \(item.weightKg) (плановый 80, а не вчерашние 60), зоны нет, множитель \(shown.readinessMultiplier)")
        t.check(shown.createdAt == late.createdAt && shown.validationError == nil, "дата плана сохранена, документ верный")
    } else {
        t.check(false, "создано 23:59, сейчас 00:01: ожидался outdated")
    }

    t.check(status(morning, used: at(11, 19), now: at(12, 18)) == .today(morning),
            "этот день программы уже был вчера, задание новое: today")
    t.check(status(morning, used: at(12, 11), now: at(12, 18)) == .used(morning), "создано сегодня до отметки: used")
    let resent = sample(createdAt: at(12, 20))
    t.check(status(resent, used: at(12, 11), now: at(12, 21)) == .used(resent),
            "то же задание прислано ещё раз после тренировки, в тот же день: used")
    t.check(status(morning, used: at(12, 11), usedDay: UUID(), now: at(12, 18)) == .today(morning),
            "использован другой день программы: today")
    t.check(status(morning, used: at(12, 19), now: at(13, 9)) == .used(morning.withoutReadiness),
            "использовано вчера, новое не приходило: used с плановыми весами")
    t.check(status(late, used: at(13, 0, 30), now: at(13, 9)) == .used(late.withoutReadiness),
            "создано 23:59, тренировка началась за полночь: used")
    let tomorrow = sample(createdAt: at(13, 9))
    t.check(status(tomorrow, now: at(12, 18)) == .outdated(tomorrow.withoutReadiness),
            "дата задания завтра (сбились часы): outdated")

    t.check(morning.hasSameContent(as: resent) && morning != resent, "другое только createdAt: содержание то же, отправлять незачем")
    var changed = resent
    changed.exercises[0].weightKg = 57.5
    t.check(!morning.hasSameContent(as: changed), "другой вес: содержание другое")
}

private func nextAssignmentTests(_ t: TestRunner) {
    t.section("Задание для карточки и для отправки: одна функция")
    let program = TrainingProgram.suggested(experience: .novice, goal: .general, now: at(10, 9))
    let first = DayAssignment.next(program: program, records: [], readiness: .notCalculated, now: at(12, 9))
    t.check(first?.dayTitle == "День А" && first?.createdAt == at(12, 9), "записей нет: \(first?.dayTitle ?? "nil"), время создания то, что передано")

    let set = Recording.SetRow(setNumber: 1, exercise: Exercise.squat.rawValue, weightKg: 20, tStart: 1, tEnd: 30,
                               repsCounted: 8, repsActual: 8, rir: .oneOrTwo)
    let start = at(11, 18)
    let id = UUID()
    let folder = Recording.sessionFolderName(start: start, sessionID: id, timeZone: moscow.timeZone)
    let meta = Recording.Meta(formatVersion: Recording.formatVersion, sessionID: id, folderName: folder,
                              timeZoneIdentifier: "Europe/Moscow",
                              startAnchor: Recording.ClockAnchor(date: start, systemUptime: 0),
                              endAnchor: Recording.ClockAnchor(date: start.addingTimeInterval(600), systemUptime: 600),
                              requestedMotionHz: 100, files: [])
    let record = Recording.sessionOverview(folderName: folder, metaData: try? Recording.encodeMeta(meta),
                                           setsData: Recording.csvData([set]), files: [:])
    let second = DayAssignment.next(program: program, records: [record], readiness: .notCalculated, now: at(12, 9))
    t.check(second?.dayTitle == "День Б", "вчера был присед (День А): следующий \(second?.dayTitle ?? "nil")")
}
