// Первый запуск: анкета из трёх коротких шагов и предложенная программа.
// Если пропал один из двух файлов, спрашивается только недостающее (Shared/Plan/PlanSetup).
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct OnboardingScreen: View {
    @Environment(PlanStore.self) private var plan
    /// Состояние, а не параметр: если программа записалась, а анкета нет, хранилище
    /// уже считает программу готовой, но человек должен остаться на своём шаге.
    @State private var setup: PlanSetup
    @State private var step: PlanSetup.Step
    @State private var draft: ProfileDraft
    @State private var program: TrainingProgram?
    /// Введённые веса по id упражнения программы.
    @State private var weights: [UUID: String]

    /// - Parameter profile: готовая анкета, если пропала только программа.
    init(setup: PlanSetup, profile: UserProfile?) {
        let suggested = profile.map {
            TrainingProgram.suggested(experience: $0.experience, goal: $0.goal, now: Date())
        }
        _draft = State(initialValue: profile.map(ProfileDraft.init) ?? ProfileDraft())
        _setup = State(initialValue: setup)
        _step = State(initialValue: setup.firstStep)
        _program = State(initialValue: suggested)
        _weights = State(initialValue: suggested.map(Self.startWeights) ?? [:])
    }

    var body: some View {
        NavigationStack {
            AirScroll {
                VStack(alignment: .leading, spacing: 20) {
                    ScreenHeader(title: header.title, subtitle: header.subtitle)
                    if let problem = plan.problem { ProblemText(problem) }
                    if setup == .profile, let days = plan.program?.days.count {
                        Text(verbatim: "Ваша программа сохранилась: \(PlanText.days(days)). "
                            + "Дни и веса останутся прежними, заполните только анкету.")
                    }
                }
                switch step {
                case .about:
                    AboutFields(draft: $draft)
                    FootnoteText("Анкета не заменяет консультацию врача.")
                case .experience:
                    ExperienceFields(draft: $draft)
                case .program:
                    programSections
                }
            }
            // Новый шаг начинается сверху, а не там, где докрутили прежний.
            .id(step)
            .keyboardDoneButton()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .about {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Назад") { back() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                BottomBar(title: buttonTitle, reason: reason) { next() }
                    .airBottomBar()
            }
        }
    }

    private var title: String {
        "Шаг \((setup.steps.firstIndex(of: step) ?? 0) + 1) из \(setup.steps.count)"
    }

    private var header: (title: String, subtitle: String?) {
        switch step {
        case .about: ("О себе", nil)
        case .experience: ("Опыт и цель", "От них зависят подходы и повторения")
        case .program: ("Программа", "Начинаем с пустого грифа. Знаете рабочие веса, поставьте свои")
        }
    }

    private var buttonTitle: String {
        guard step == setup.steps.last else { return "Далее" }
        return setup == .profile ? "Сохранить" : "Начать"
    }

    // MARK: - Шаг 3

    @ViewBuilder
    private var programSections: some View {
        ForEach(program?.days ?? []) { day in
            AirSection(title: day.title) {
                ForEach(day.exercises) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "\(item.exercise.name), \(item.sets) × \(item.reps)")
                            .font(.headline)
                            .accessibilityLabel(Text(verbatim: "\(item.exercise.name), "
                                + PlanText.spokenScheme(sets: item.sets, reps: item.reps)))
                        WeightField(exercise: item.exercise, text: weightBinding(item.id))
                        if item.exercise == .deadlift {
                            FootnoteText("Поставьте гриф на подставки или введите свой вес.")
                        }
                    }
                    .padding(.vertical, 12)
                    .airRow()
                }
            }
        }
        if let experience = draft.experience {
            FootnoteText("Дни идут по кругу, \(TrainingProgram.frequencyText(experience)). "
                + "Всё можно поменять потом во вкладке «Программа».")
        }
    }

    private func weightBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { weights[id] ?? "" }, set: { weights[id] = $0 })
    }

    private static func startWeights(_ program: TrainingProgram) -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: program.days.flatMap(\.exercises).map {
            ($0.id, WeightText.kilograms($0.planWeightKg))
        })
    }

    /// Программа с введёнными весами; nil, пока хоть один вес неверен.
    private func finished() -> TrainingProgram? {
        guard var result = program else { return nil }
        for d in result.days.indices {
            for e in result.days[d].exercises.indices {
                let item = result.days[d].exercises[e]
                guard let weight = WeightText.planWeight(fromInput: weights[item.id] ?? "", for: item.exercise)
                else { return nil }
                result.days[d].exercises[e].planWeightKg = weight
            }
        }
        return result
    }

    // MARK: - Переходы

    private var reason: String? {
        switch step {
        case .about: draft.aboutError(currentYear: ProfileDraft.currentYear)
        case .experience: draft.experienceError
        case .program: finished() == nil ? "Проверьте веса: от 20 до 300 кг" : nil
        }
    }

    private func back() {
        step = step == .program ? .experience : .about
    }

    private func next() {
        switch step {
        case .about:
            step = .experience
        case .experience:
            guard setup.steps.contains(.program) else {
                // Программа уцелела: пишется одна анкета.
                finish(program: nil)
                return
            }
            guard let experience = draft.experience, let goal = draft.goal else { return }
            // Вернулись и ничего не поменяли: введённые веса остаются. Схема другая:
            // веса заново с грифа, вес для 4 повторений нельзя молча назначить на 10.
            let scheme = TrainingProgram.scheme(experience: experience, goal: goal)
            let current = program?.days.first?.exercises.first
            if current?.sets != scheme.sets || current?.reps != scheme.reps {
                let suggested = TrainingProgram.suggested(experience: experience, goal: goal, now: Date())
                program = suggested
                weights = Self.startWeights(suggested)
            }
            step = .program
        case .program:
            // Кнопка с неверным весом не нажимается, это запас на будущее.
            guard var ready = finished() else { return }
            // Круг начинается сейчас, а не когда программу предложили.
            ready.cycleStart.date = Date()
            finish(program: ready)
        }
    }

    private func finish(program: TrainingProgram?) {
        guard let profile = draft.profile(currentYear: ProfileDraft.currentYear) else {
            // Анкета из старого файла могла выйти за границы возраста: назад к полям.
            step = .about
            return
        }
        plan.start(profile: profile, program: program)
    }
}
