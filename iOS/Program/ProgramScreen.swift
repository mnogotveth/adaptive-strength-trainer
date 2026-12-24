// Вкладка «Программа»: дни переключателем, числа меняются на месте и сразу записываются.
// Границы, сетка веса и состав дня в Shared/Catalog/PlanEdit.swift (покрыты самотестом).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ProgramScreen: View {
    private struct Selection: Equatable {
        var itemID: UUID
        var number: PlanNumber
    }

    private enum Sheet: Identifiable {
        case picker(TrainingDay), title(TrainingDay), weight(PlannedExercise), technique(TrainingExercise)

        var id: String {
            switch self {
            case .picker: "picker"
            case .title: "title"
            case .weight: "weight"
            case .technique(let exercise): exercise.code
            }
        }
    }

    @Environment(PlanStore.self) private var plan
    @EnvironmentObject private var records: RecordsStore
    /// nil: показан день следующей тренировки.
    @State private var dayID: UUID?
    /// Новый день без упражнений. Пустой день программа не хранит, поэтому до первого
    /// упражнения он живёт только здесь.
    @State private var newDay: TrainingDay?
    @State private var selection: Selection?
    @State private var sheet: Sheet?
    @State private var removing: PlannedExercise?
    @State private var confirmsDayRemoval = false
    /// Правка отсюда не записалась: причину показать внизу, рядом с пальцем, а не наверху экрана.
    @State private var saveFailed = false

    private var days: [TrainingDay] { (plan.program?.days ?? []) + [newDay].compactMap { $0 } }

    private var nextDayID: UUID? {
        plan.program.flatMap {
            ProgramCycle.nextDay(in: $0, sessions: records.records.compactMap(CompletedSession.init))?.id
        }
    }

    var body: some View {
        let days = days
        let nextDayID = nextDayID
        let day = days.first { $0.id == dayID } ?? days.first { $0.id == nextDayID } ?? days.first
        NavigationStack {
            ScrollViewReader { proxy in
                AirScroll(isTab: true) {
                    if !saveFailed, plan.problem != nil { PlanProblemCard() }
                    VStack(alignment: .leading, spacing: 20) {
                        ScreenHeader(title: "Программа", subtitle: "Нажмите на число, чтобы изменить")
                        if let day { content(day, days: days, isNext: day.id == nextDayID) }
                    }
                    footer
                }
                .onChange(of: selection) { _, new in
                    guard let new else { return }
                    // Панель появляется в этом же кадре: прокрутить можно, когда место под неё уже отдано.
                    Task { withAnimation { proxy.scrollTo(new.itemID) } }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) { if let day { bottom(day) } }
            .sheet(item: $sheet, content: sheetContent)
        }
        // День закрепляется: иначе после правки состава экран сам перескочил бы на другой.
        .onAppear { if dayID == nil { dayID = day?.id } }
        #if DEBUG
        .onAppear(perform: applyDemo)
        #endif
    }

    // MARK: - День

    @ViewBuilder
    private func content(_ day: TrainingDay, days: [TrainingDay], isNext: Bool) -> some View {
        SegmentSwitch(items: days.map(\.id), selection: Binding(get: { day.id }, set: { show($0) }),
                      title: { id in days.first { $0.id == id }?.title ?? "" })
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                // В трети ширины длинное название обрезано, полное должно быть где-то видно.
                if (2...3).contains(days.count), day.title.count > 10 {
                    Text(verbatim: day.title).font(.headline)
                }
                if day.id == newDay?.id {
                    FootnoteText("День сохранится с первым упражнением")
                } else if isNext {
                    Text("Следующая тренировка")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                } else {
                    LinkButton("Начать с этого дня") {
                        plan.chooseDay(day, now: Date())
                        saveFailed = plan.problem != nil
                    }
                    .font(.subheadline)
                }
            }
            Spacer(minLength: 0)
            dayMenu(day)
        }
        if day.exercises.isEmpty {
            emptyDay(day)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(day.exercises) { item in
                    PlannedExerciseRow(item: item, selected: selection?.itemID == item.id ? selection?.number : nil) { number in
                        let new = Selection(itemID: item.id, number: number)
                        selection = selection == new ? nil : new
                    } onStep: { number, up in
                        step(item.id, number, up: up)
                    } onOpenTechnique: {
                        sheet = .technique(item.exercise)
                    } menu: {
                        itemMenu(item, in: day)
                    }
                    .id(item.id)
                }
                if day.isFull {
                    FootnoteText("В дне не больше \(PlanLimits.exercisesPerDay.upperBound) упражнений.")
                        .padding(.top, 16)
                } else {
                    LinkButton("Добавить упражнение", alignment: .center) { sheet = .picker(day) }
                        .padding(.top, 6)
                }
            }
            .confirmationDialog("Убрать «\(removing?.exercise.name ?? "")» из дня?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { item in
                Button("Убрать", role: .destructive) {
                    var changed = day
                    changed.exercises.removeAll { $0.id == item.id }
                    selection = nil
                    save(changed)
                }
            } message: { _ in
                Text("Вес и подходы этого упражнения в дне пропадут. Записи тренировок останутся.")
            }
        }
    }

    private func emptyDay(_ day: TrainingDay) -> some View {
        Card {
            VStack(spacing: 10) {
                Text("В этом дне пусто")
                    .font(.title3.weight(.semibold))
                Text("Добавьте упражнение, и день войдёт в программу.")
                    .foregroundStyle(Theme.secondaryText)
                Button("Добавить упражнение") { sheet = .picker(day) }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
    }

    private func dayMenu(_ day: TrainingDay) -> some View {
        let isNew = day.id == newDay?.id
        // Новый пустой день в файле ещё не записан: рядом с ним сохранённый может быть последним.
        let canDelete = isNew || (plan.program?.days.count ?? 0) > 1
        return Menu {
            Button("Переименовать день", systemImage: "pencil") { sheet = .title(day) }
            if days.count < PlanLimits.days.upperBound, newDay == nil {
                Button("Новый день", systemImage: "plus", action: startNewDay)
            }
            if canDelete {
                Button("Удалить день", systemImage: "trash", role: .destructive) {
                    // Пустой новый день терять нечего, спрашивать не о чем.
                    if isNew { (newDay, dayID) = (nil, nextDayID) } else { confirmsDayRemoval = true }
                }
            } else {
                Button("Последний день удалить нельзя") {}.disabled(true)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: "\(day.title), действия"))
        .confirmationDialog("Удалить день «\(day.title)»?", isPresented: $confirmsDayRemoval, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                saveFailed = !plan.deleteDay(id: day.id)
                if !saveFailed { (dayID, selection) = (nextDayID, nil) }
            }
        } message: {
            Text("Веса этого дня пропадут. Записи тренировок останутся.")
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: PlannedExercise, in day: TrainingDay) -> some View {
        Picker("Запас в конце подхода", selection: Binding(get: { item.targetReserve }, set: { reserve in
            var changed = item
            changed.targetReserve = reserve
            replace(changed, in: day)
        })) {
            ForEach(ReserveMark.allCases, id: \.self) { Text(verbatim: $0.code).tag($0) }
        }
        .pickerStyle(.menu)
        Section {
            Button("Техника", systemImage: "book") { sheet = .technique(item.exercise) }
            // Порядок через меню, а не перетаскиванием: одинаково доступно с VoiceOver.
            Button("Выше", systemImage: "arrow.up") { move(item, up: true, in: day) }
                .disabled(item.id == day.exercises.first?.id)
            Button("Ниже", systemImage: "arrow.down") { move(item, up: false, in: day) }
                .disabled(item.id == day.exercises.last?.id)
        }
        if day.exercises.count > 1 {
            Button("Убрать из дня", systemImage: "trash", role: .destructive) { removing = item }
        } else {
            Button("Единственное убрать нельзя") {}.disabled(true)
        }
    }

    // MARK: - Низ экрана

    @ViewBuilder
    private var footer: some View {
        if let program = plan.program {
            AirSection {
                if days.count < PlanLimits.days.upperBound {
                    if newDay == nil {
                        Button(action: startNewDay) {
                            LinkRow(title: "Новый день", subtitle: "Сейчас в круге \(PlanText.days(program.days.count))",
                                    showsChevron: false)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    FootnoteText("Больше семи дней в круге не бывает.")
                }
                NavigationLink {
                    ExercisesScreen()
                } label: {
                    let count = program.activeCustomExercises.count
                    LinkRow(title: "Мои упражнения", subtitle: count == 0 ? "Гантели, тренажёры, свой вес"
                        : "\(count) \(PlanText.plural(count, "упражнение", "упражнения", "упражнений"))")
                }
                .buttonStyle(.plain)
                if let profile = plan.profile {
                    FootnoteText("Дни идут по кругу. Обычно \(TrainingProgram.frequencyText(profile.experience)).")
                        .padding(.top, 14)
                }
            }
        }
    }

    @ViewBuilder
    private func bottom(_ day: TrainingDay) -> some View {
        let item = day.exercises.first { $0.id == selection?.itemID }
        let failure = saveFailed ? plan.problem : nil
        if item != nil || failure != nil {
            VStack(spacing: 8) {
                if let failure {
                    BottomProblem(failure)
                        .padding(16)
                        .background(Theme.quietFill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .onTapGesture { (plan.problem, saveFailed) = (nil, false) }
                        .accessibilityHint("Касание скрывает сообщение")
                        .accessibilityAddTraits(.isButton)
                }
                if let item, let number = selection?.number {
                    PlanNumberPanel(item: item, number: number) { up in
                        step(item.id, number, up: up)
                    } onType: {
                        sheet = .weight(item)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 8)
            // Без подложки строки видны обрезками по бокам панели и в щели под ней.
            .background {
                LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0),
                                       .init(color: Theme.background, location: 0.25)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .picker(let day):
            ExercisePicker(day: day) { exercise in
                var changed = day
                let scheme = plan.profile.map { TrainingProgram.scheme(experience: $0.experience, goal: $0.goal) }
                    ?? TrainingProgram.scheme(experience: .novice, goal: .general)
                if let reason = changed.add(exercise, scheme: scheme) { return reason }
                return save(changed) ? nil : plan.problem ?? "Программа не сохранена"
            }
        case .title(let day):
            DayTitleSheet(title: day.title) { title in
                var changed = day
                changed.title = title
                return save(changed) ? nil : plan.problem ?? "Программа не сохранена"
            }
        case .weight(let item):
            PlanWeightSheet(item: item) { weight in
                guard let day = days.first(where: { $0.exercises.contains { $0.id == item.id } }) else { return nil }
                var changed = item
                changed.planWeightKg = weight
                return replace(changed, in: day) ? nil : plan.problem ?? "Программа не сохранена"
            }
        case .technique(let exercise):
            NavigationStack {
                ExerciseCard(exercise: exercise)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Готово") { self.sheet = nil }
                        }
                    }
            }
        }
    }

    // MARK: - Правки. Числа берутся из хранилища: не записалось, значит на экране прежнее число.

    private func show(_ id: UUID) {
        (dayID, selection) = (id, nil)
    }

    private func startNewDay() {
        guard let program = plan.program else { return }
        let day = TrainingDay(id: UUID(), title: program.newDayTitle, exercises: [])
        newDay = day
        show(day.id)
    }

    /// Упражнение ищется заново по id: при удержании «плюса» система повторяет действие, взятое
    /// в момент нажатия, и число, запомненное в нём, было бы уже старым.
    private func step(_ id: UUID, _ number: PlanNumber, up: Bool) {
        guard let day = days.first(where: { $0.exercises.contains { $0.id == id } }),
              let changed = day.exercises.first(where: { $0.id == id })?.stepped(number, up: up) else { return }
        replace(changed, in: day)
    }

    private func move(_ item: PlannedExercise, up: Bool, in day: TrainingDay) {
        var changed = day
        if changed.move(id: item.id, up: up) { save(changed) }
    }

    @discardableResult
    private func replace(_ item: PlannedExercise, in day: TrainingDay) -> Bool {
        var changed = day
        guard let index = changed.exercises.firstIndex(where: { $0.id == item.id }) else { return false }
        changed.exercises[index] = item
        return save(changed)
    }

    @discardableResult
    private func save(_ day: TrainingDay) -> Bool {
        // Программу могли заменить в «Профиле», и закреплённого дня уже нет.
        dayID = day.id
        // Новый день без упражнений: менять пока можно только название, записывать нечего.
        if day.id == newDay?.id, day.exercises.isEmpty {
            newDay = day
            return true
        }
        saveFailed = !plan.saveDay(day)
        if !saveFailed, day.id == newDay?.id { newDay = nil }
        return !saveFailed
    }

    #if DEBUG
    private func applyDemo() {
        guard let demo = ProgramDemo.current, selection == nil else { return }
        if demo.isNewDay { return startNewDay() }
        guard let program = plan.program, program.days.indices.contains(demo.day) else { return }
        let day = program.days[demo.day]
        dayID = day.id
        if let number = demo.number, day.exercises.indices.contains(demo.item) {
            let item = day.exercises[demo.item]
            selection = Selection(itemID: item.id, number: number)
            if demo.failsToSave { step(item.id, number, up: true) }
        }
        switch demo.sheet {
        case .picker: sheet = .picker(day)
        case .title: sheet = .title(day)
        case .weight: sheet = .weight(day.exercises[demo.item])
        case .technique: sheet = .technique(day.exercises[demo.item].exercise)
        case nil: break
        }
    }
    #endif
}
