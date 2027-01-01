// Экран подхода: счёт повторений на весь экран и «Конец подхода». У своего упражнения
// вместо счёта время подхода: считать его часы не умеют и не делают вид, что считают.
// Темпа здесь нет намеренно: подсказка могла бы повлиять на отметку запаса.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct SetScreen: View {
    @ObservedObject var controller: WorkoutController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isCounted: Bool { controller.snapshot.currentExercise?.base != nil }
    /// Без датчика счёт навсегда остался бы нулём: честнее сказать, что его нет.
    private var hasNoSensor: Bool { isCounted && !controller.isMotionAvailable }

    var body: some View {
        FixedScreen {
            if hasNoSensor {
                StateHeader(systemImage: "questionmark", color: WatchTheme.warning, title: "Счёта нет",
                            note: "Датчик движения недоступен. Повторения введёте сами")
                    .besideClock()
            } else {
                title
                Group {
                    if isCounted { counted } else { timed }
                }
                .frame(minHeight: 0, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
                HStack {
                    if isCounted, let target = controller.guide.target {
                        Text(verbatim: "из \(target.reps)")
                            .accessibilityLabel(Text(verbatim: "Цель \(WorkoutText.reps(target.reps))"))
                    }
                    Spacer(minLength: 4)
                    if let start = controller.startDate {
                        // Датчик может замолчать: тогда прочерк, а не последнее число.
                        TimelineView(.periodic(from: start, by: 5)) { context in
                            HeartRateLabel(bpm: controller.snapshot.freshHeartRate(at: context.date.timeIntervalSince(start)))
                        }
                    }
                }
                .font(.system(size: 15))
            }
        } bottom: {
            // Нажимать до возврата штанги на стойки: возврат даёт лишнее движение.
            Button("Конец подхода") { controller.endSet() }
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
        .topGlow(hasNoSensor ? WatchTheme.warning : nil)
    }

    private var title: some View {
        let guide = controller.guide
        return NameAndLoad(name: controller.snapshot.currentExercise?.name ?? "",
                           load: WorkoutText.weight(step: guide.weightStep, guide.exercise).text)
            .foregroundStyle(WatchTheme.secondaryText)
    }

    private var counted: some View {
        // Счёт приходит из регистратора и обновляется, только когда изменился.
        Text(verbatim: "\(controller.snapshot.repCount)")
            .font(.number(92))
            // У цифр нет хвостов, лишняя высота строки пустая: без этого SwiftUI сжал бы число.
            .fixedSize()
            .contentTransition(reduceMotion ? .identity : .numericText(value: Double(controller.snapshot.repCount)))
            .animation(reduceMotion ? nil : .snappy, value: controller.snapshot.repCount)
            .accessibilityLabel(Text(verbatim: WorkoutText.reps(controller.snapshot.repCount)))
    }

    private var timed: some View {
        VStack(spacing: 2) {
            if let start = controller.startDate, let setStart = controller.snapshot.setStartedAt {
                // Время идёт само, снимки от очереди записи для этого не нужны.
                Text(start.addingTimeInterval(setStart), style: .timer)
                    .font(.number(50))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Text("Повторения введёте сами")
                .font(.system(size: 13))
                .foregroundStyle(WatchTheme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}
