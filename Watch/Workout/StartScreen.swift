// Стартовый экран часов: утро и «Начать». Ниже по прокрутке весь план, свободная
// тренировка, отправка записей и ошибки.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct StartScreen: View {
    @ObservedObject var controller: WorkoutController
    @ObservedObject var sender: SessionSender
    @ObservedObject var assignments: AssignmentStore
    /// Смена состояния перерисовывает экран: после полуночи план становится вчерашним.
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let status = assignments.status(now: Date())
        ScrollView {
            VStack(spacing: 6) {
                // Ошибка запуска важнее плана: без неё непонятно, почему ничего не началось.
                if let error = controller.errorText {
                    MessageLine(text: error, isError: true)
                }
                if let problem = assignments.problem {
                    MessageLine(text: problem, isError: true)
                }
                switch status {
                case .none:
                    StateHeader(systemImage: "applewatch", color: WatchTheme.secondaryText, title: "Плана нет",
                                note: "Откройте «Тренер» на iPhone, чтобы получить план")
                case .today(let assignment):
                    if let zone = assignment.zone, let marks = assignment.readinessMarks {
                        MorningView(zone: zone, marks: marks, first: assignment.exercises.first)
                            // Слово дня левее времени системы, но не вплотную к нему.
                            .padding(.top, -15)
                            .padding(.bottom, 8)
                        PlanCard(assignment: assignment, note: nil)
                    } else {
                        // Норма ещё набирается, готовность не посчитана или на iPhone старое приложение: полосы нет.
                        PlanCard(assignment: assignment, note: assignment.startNote)
                    }
                case .outdated(let assignment):
                    PlanCard(assignment: assignment, note: "План от \(Self.day(assignment.createdAt)), готовность не учтена")
                case .used(let assignment):
                    StateHeader(systemImage: "checkmark.circle", color: WatchTheme.good, title: "План уже выполнялся",
                                note: assignment.dayTitle)
                        .besideClock()
                    Button("Повторить план") { controller.startWorkout(assignment: assignment) }
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                }
                if hasPlan(status) {
                    freeButton
                        .buttonStyle(CapsuleButtonStyle(kind: .quiet))
                }
                TransferNotes(sender: sender)
            }
            .font(.footnote)
            .padding(.horizontal, WatchTheme.textInset)
            .padding(.bottom, 6)
            .disabled(controller.isStarting)
        }
        .topGlow(glow(status))
        .pinnedButton(buttonKind(status)) {
            mainButton(status)
                .disabled(controller.isStarting)
        }
        .onAppear {
            sender.sendPending()
        }
    }

    @ViewBuilder
    private func mainButton(_ status: AssignmentStatus) -> some View {
        switch status {
        case .none, .used:
            freeButton
        case .today(let assignment), .outdated(let assignment):
            Button(assignment.advisesRest ? "Всё же начать" : "Начать") { controller.startWorkout(assignment: assignment) }
        }
    }

    /// Коротко, потому что «Свободная тренировка» целиком на 40 мм не помещается.
    private var freeButton: some View {
        Button("Свободная") { controller.startWorkout(assignment: nil) }
            .accessibilityLabel("Свободная тренировка")
    }

    /// Яркая кнопка только там, где приложение и правда предлагает начать: в красный день оно
    /// советует отдых, а свободная тренировка это запасной путь.
    private func buttonKind(_ status: AssignmentStatus) -> CapsuleButtonStyle.Kind {
        switch status {
        case .none, .used: .quiet
        case .today(let assignment), .outdated(let assignment): assignment.advisesRest ? .quiet : .main
        }
    }

    private func glow(_ status: AssignmentStatus) -> Color? {
        switch status {
        case .none: WatchTheme.accent
        case .used: WatchTheme.good
        case .today(let assignment): assignment.zone.map(WatchTheme.zone)
        case .outdated: nil
        }
    }

    /// Начать можно по плану, значит свободная тренировка уходит во второй ряд.
    private func hasPlan(_ status: AssignmentStatus) -> Bool {
        switch status {
        case .none, .used: false
        case .today, .outdated: true
        }
    }

    /// «12 декабря».
    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU")))
    }
}

private struct PlanCard: View {
    let assignment: DayAssignment
    let note: String?

    private var isCompact: Bool { note != nil || assignment.exercises.count > 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: assignment.dayTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if isCompact {
                    // Единица одна на столбец: в каждой строке она отняла бы место у названия.
                    Spacer(minLength: 4)
                    Text("кг")
                        .font(.system(size: 11))
                        .foregroundStyle(WatchTheme.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            if let note {
                Text(verbatim: note)
                    .font(.system(size: 12))
                    .foregroundStyle(WatchTheme.secondaryText)
                    .lineLimit(2)
            }
            if !isCompact {
                ForEach(assignment.exercises, id: \.exercise.code) { item in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0) {
                            name(item)
                            scheme(item)
                        }
                        Spacer(minLength: 0)
                        WeightLabel(weight: item.weight, size: 24)
                    }
                    .modifier(SpokenExercise(item: item))
                }
            } else {
                // Больше строк: каждая в одну линию, чтобы план был виден без прокрутки.
                VStack(spacing: 2) {
                    ForEach(assignment.exercises, id: \.exercise.code) { item in
                        HStack(spacing: 4) {
                            name(item)
                            Spacer(minLength: 0)
                            scheme(item)
                                .layoutPriority(1)
                            // «свой вес» длиннее любого числа: мельче, чтобы осталось место названию.
                            Text(verbatim: item.weight.value)
                                .font(.number(item.weight.unit == nil ? 11 : 16))
                                .layoutPriority(1)
                        }
                        .modifier(SpokenExercise(item: item))
                    }
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Список шире остального текста: в его строках на счету каждый пункт.
        .padding(.horizontal, isCompact ? -4 : 0)
    }
}

private extension DayAssignment {
    var zone: ReadinessZone? { ReadinessZone.allCases.first { $0.code == readinessZone } }
}

private extension AssignedExercise {
    var weight: WeightDisplay { WeightDisplay(weightKg, exercise.equipment) }
}

extension PlanCard {
    private func name(_ item: AssignedExercise) -> some View {
        Text(verbatim: item.exercise.name)
            .font(.footnote.weight(.medium))
    }

    private func scheme(_ item: AssignedExercise) -> some View {
        // Узкие пробелы: в списке из четырёх упражнений на счету каждый пункт ширины.
        Text(verbatim: "\(item.sets)\u{2009}×\u{2009}\(item.reps)")
            .font(.system(size: isCompact ? 11 : 12).monospacedDigit())
            .foregroundStyle(WatchTheme.secondaryText)
    }
}

/// Для VoiceOver строка упражнения это одна фраза.
private struct SpokenExercise: ViewModifier {
    let item: AssignedExercise

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: PlanText.spoken(item.exercise, sets: item.sets, reps: item.reps,
                                                               weightKg: item.weightKg, planWeightKg: item.planWeightKg)))
    }
}

/// Что ещё не ушло на iPhone. Когда всё доставлено, ничего не показывает.
private struct TransferNotes: View {
    @ObservedObject var sender: SessionSender

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if sender.pendingCount > 0 {
                Text("Ждут отправки: \(sender.pendingCount)")
            }
            // Папки без meta.json: приложение закрылось посреди тренировки.
            // Они не отправляются, но и не удаляются.
            if sender.unclosedCount > 0 {
                Text("Оборванных записей: \(sender.unclosedCount)")
            }
            if let error = sender.lastError ?? sender.unreadableNote ?? sender.cleanupNote {
                MessageLine(text: error, isError: true)
            }
        }
        .foregroundStyle(WatchTheme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
