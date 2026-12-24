// Между подходами: отдых, «Перед подходом», «План выполнен» или вопрос о завершении. Что
// показать, решают состояние отдыха и ход тренировки, экран только выбирает.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct BetweenSetsScreen: View {
    @ObservedObject var controller: WorkoutController
    @State private var isConfirmingEnd: Bool
    @State private var isChanging = false
    /// «Ещё подход» после выполненного плана.
    @State private var wantsExtraSet = false

    init(controller: WorkoutController, isConfirmingEnd: Bool = false) {
        self.controller = controller
        _isConfirmingEnd = State(initialValue: isConfirmingEnd)
    }

    var body: some View {
        if isConfirmingEnd {
            ConfirmScreen(question: "Завершить тренировку?", destructive: "Завершить", cancel: "Продолжить",
                          confirm: { controller.endWorkout() }, dismiss: { isConfirmingEnd = false })
        } else {
            content
        }
    }

    private var content: some View {
        Group {
            if controller.guide.isPlanDone, !wantsExtraSet {
                PlanDoneView(controller: controller, finish: { isConfirmingEnd = true }, more: { wantsExtraSet = true })
            } else if let rest = controller.snapshot.rest, rest.end == nil, let startDate = controller.startDate {
                RestView(controller: controller, rest: rest, startDate: startDate, change: { isChanging = true })
            } else {
                ReadyView(controller: controller, restEnd: controller.snapshot.rest?.end, change: { isChanging = true })
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CornerButton(systemImage: "xmark", label: "Завершить тренировку") { isConfirmingEnd = true }
            }
        }
        .sheet(isPresented: $isChanging) {
            ChangeSetSheet(controller: controller)
                // Обычный фон листа полупрозрачный: сквозь него светила бы главная кнопка.
                .presentationBackground(.black)
        }
    }
}

/// Всё между крестиком и кнопкой это одна большая кнопка «Изменить»: отдельная плашка заняла бы
/// место, а в область больше 44 пунктов легче попасть.
private struct ChangeArea<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Изменить упражнение, вес или отметить разминку")
    }
}

/// Знак, что строку можно изменить касанием.
private struct ChangeMark: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(WatchTheme.secondaryText)
            .accessibilityHidden(true)
    }
}

// MARK: - Перед подходом

private struct ReadyView: View {
    @ObservedObject var controller: WorkoutController
    /// Чем кончился отдых; nil: первый подход, отдыха не было.
    let restEnd: WatchFlow.RestState.End?
    let change: () -> Void

    var body: some View {
        let guide = controller.guide
        FixedScreen(alignment: .leading) {
            if WorkoutMessages.hasAny(controller) {
                WorkoutMessages(controller: controller, isCompact: false)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .frame(height: 18)
                    .besideClock()
            }
            ChangeArea(action: change) {
                Text(verbatim: restEnd == nil ? guide.exercise.name : "Можно начинать")
                    .font(.system(size: 18, weight: .semibold))
                Text(verbatim: subtitle(guide))
                    .font(.system(size: 13))
                    .foregroundStyle(WatchTheme.secondaryText)
                HStack {
                    WeightLabel(weight: WorkoutText.weight(step: guide.weightStep, guide.exercise), size: 44)
                    Spacer(minLength: 4)
                    ChangeMark()
                }
                Text(verbatim: goal(guide))
                    .font(.system(size: 15))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } bottom: {
            // Нажимать после снятия штанги со стоек и проходки.
            Button("Начать подход") { controller.beginSet() }
                .buttonStyle(CapsuleButtonStyle(kind: .main))
        }
        .topGlow(restEnd == nil ? WatchTheme.accent : WatchTheme.good)
    }

    private func subtitle(_ guide: WatchFlow.WorkoutGuide) -> String {
        guard let restEnd else { return number(guide) }
        // Другое упражнение важнее причины: под чужим весом «можно начинать» собьёт с толку.
        if guide.exercise != controller.snapshot.lastExercise { return guide.exercise.name }
        return restEnd == .pulse ? "пульс восстановился" : "время отдыха вышло"
    }

    private func goal(_ guide: WatchFlow.WorkoutGuide) -> String {
        guard let target = guide.target else { return restEnd == nil ? "" : number(guide) }
        let reps = WorkoutText.reps(target.reps)
        return restEnd == nil ? reps : "\(reps), \(number(guide))"
    }

    private func number(_ guide: WatchFlow.WorkoutGuide) -> String {
        if guide.isWarmup { return "разминка" }
        // Без плана цели нет: только номер, чтобы не сбиться.
        guard let target = guide.target else { return "подход \(controller.snapshot.savedSetCount + 1)" }
        if target.setNumber > target.setCount { return "сверх плана" }
        // После отдыха строка делит место с повторениями: «из трёх» там уже не помещается.
        return restEnd == nil ? "подход \(target.setNumber) из \(target.setCount)" : "подход \(target.setNumber)"
    }
}

// MARK: - Отдых

/// Отсчёт и пульс, линия пульса к цели, следующий вес с причиной и кнопка.
private struct RestView: View {
    @ObservedObject var controller: WorkoutController
    let rest: WatchFlow.RestState
    let startDate: Date
    let change: () -> Void

    var body: some View {
        let start = startDate.addingTimeInterval(rest.startedAt)
        FixedScreen(alignment: .leading) {
            // Пульс может пропасть, а новых снимков от этого не приходит: возраст последнего
            // замера проверяется по часам. Конец отдыха решает очередь записи, не экран.
            TimelineView(.periodic(from: start, by: 5)) { context in
                let isLost = trace.isLost(at: context.date.timeIntervalSince(startDate),
                                          lastBpm: controller.snapshot.lastHeartRateBpm)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(timerInterval: start...start.addingTimeInterval(rest.window.maxS), countsDown: true)
                            .font(.number(32))
                            .lineLimit(1)
                            .fixedSize()
                        Spacer(minLength: 0)
                        WorkoutMessages(controller: controller, isCompact: true)
                        HeartRateLabel(bpm: isLost ? nil : controller.snapshot.lastHeartRateBpm)
                            .font(.system(size: 15))
                    }
                    // У цифр нет хвостов под строкой: запас высоты шрифта здесь лишний.
                    .frame(height: 28)
                    ChangeArea(action: change) {
                        Group {
                            if isLost, trace.points.isEmpty {
                                Text("Пульса нет. Поправьте часы")
                                    .font(.system(size: 13))
                                    .foregroundStyle(WatchTheme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                RestPulseLine(line: trace.chart(targetBpm: rest.recoveryBpm), targetBpm: rest.recoveryBpm)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .leading)
                        NextSetLabel(guide: controller.guide, lastExercise: controller.snapshot.lastExercise,
                                     tempo: controller.snapshot.lastSetTempo.flatMap(WorkoutText.tempo))
                    }
                }
            }
        } bottom: {
            Button("Начать раньше") { controller.beginSet() }
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
    }

    private var trace: WatchFlow.RestPulseTrace {
        controller.snapshot.restPulse ?? WatchFlow.RestPulseTrace(startedAt: rest.startedAt, window: rest.window)
    }
}

/// Следующий подход: вес, повторения и почему столько. Другое упражнение названо вместо
/// причины: у него своего совета ещё нет.
private struct NextSetLabel: View {
    let guide: WatchFlow.WorkoutGuide
    let lastExercise: TrainingExercise?
    let tempo: String?

    private var isSameExercise: Bool { guide.exercise == lastExercise }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: isSameExercise ? "Дальше \(load)" : guide.exercise.name)
                    .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    // Тесно бывает по высоте, а сжиматься тогда должна линия, а не вес.
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                ChangeMark()
            }
            if let detail {
                Text(verbatim: detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(isSameExercise && advice?.isLowered == true ? WatchTheme.warning : WatchTheme.secondaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    private var load: String {
        let weight = WorkoutText.weight(step: guide.weightStep, guide.exercise).text
        return guide.target.map { "\(weight) × \($0.reps)" } ?? weight
    }

    /// Совет, только если предложен именно он: вес, поставленный вручную, им не объясняется.
    private var advice: WatchFlow.GuideAdvice? {
        guide.advice.flatMap { $0.weightKg == guide.exercise.weightGrid.kg(step: guide.weightStep) ? $0 : nil }
    }

    private var detail: String? {
        if !isSameExercise { return guide.isWarmup ? "\(load), разминка" : load }
        let parts = [guide.isWarmup ? "разминка" : advice?.restText, tempo].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// VoiceOver места не занимает, поэтому здесь и упражнение, и полный совет.
    private var spoken: String {
        var text = "Далее: \(guide.exercise.name), "
            + WorkoutText.weight(step: guide.weightStep, guide.exercise).spoken
        if guide.isWarmup { text += ", разминка" }
        if let target = guide.target { text += ", \(WorkoutText.reps(target.reps))" }
        return ([text] + [guide.advice?.spokenText, tempo].compactMap { $0 }).joined(separator: ". ")
    }
}

// MARK: - План выполнен

private struct PlanDoneView: View {
    @ObservedObject var controller: WorkoutController
    let finish: () -> Void
    let more: () -> Void

    var body: some View {
        FixedScreen {
            StateHeader(systemImage: "checkmark.circle", color: WatchTheme.good, title: "План выполнен", note: note)
                .besideClock()
            WorkoutMessages(controller: controller, isCompact: false)
        } bottom: {
            Button("Завершить", action: finish)
                .buttonStyle(CapsuleButtonStyle(kind: .main))
            Button("Ещё подход", action: more)
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
        .topGlow(WatchTheme.good)
    }

    private var note: String {
        let duration = controller.startDate.map { ", " + ReadinessReason.duration(Date().timeIntervalSince($0)) } ?? ""
        return PlanText.sets(controller.snapshot.savedSetCount) + duration
    }
}

// MARK: - Сообщения

/// Предупреждение и ошибки: HealthKit, датчик, запись на диск. На 40 мм длинный текст
/// вытеснил бы вес и кнопку, поэтому на экране значок с одним словом, а полный текст по касанию.
struct WorkoutMessages: View {
    @ObservedObject var controller: WorkoutController
    /// Только значок: рядом есть строка поважнее.
    let isCompact: Bool
    @State private var isShowingAll = false

    static func hasError(_ controller: WorkoutController) -> Bool {
        controller.snapshot.writeFailure != nil || controller.errorText != nil
    }

    static func hasAny(_ controller: WorkoutController) -> Bool {
        hasError(controller) || controller.warning != nil
    }

    var body: some View {
        // Ошибка записи первой: из-за неё пропадают данные.
        let errors = [controller.snapshot.writeFailure, controller.errorText].compactMap { $0 }
        let all = errors + [controller.warning].compactMap { $0 }
        if !all.isEmpty {
            Button { isShowingAll = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    if !isCompact {
                        Text(errors.isEmpty ? "Внимание" : "Ошибка")
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(errors.isEmpty ? WatchTheme.warning : WatchTheme.danger)
                // Значок маленький, а касаться его должно быть легко.
                .padding(isCompact ? 14 : 4)
                .contentShape(Rectangle())
                .padding(isCompact ? -14 : 0)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(errors.isEmpty ? "Предупреждение" : "Ошибка")
            .accessibilityHint("Показать полностью")
            .sheet(isPresented: $isShowingAll) {
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(all, id: \.self) { text in
                                MessageLine(text: text, isError: errors.contains(text))
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CornerButton(systemImage: "xmark", label: "Закрыть") { isShowingAll = false }
                        }
                    }
                }
                .presentationBackground(.black)
            }
        }
    }
}
