// Тренировка на «Сегодня»: веса на сегодня рядом с плановыми и передача плана на часы.
// Кнопки «Начать» нет: подходы записывают часы.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct WorkoutSection: View {
    let readiness: TodayReadiness
    let assignment: DayAssignment?
    @Environment(PlanStore.self) private var plan
    @EnvironmentObject private var records: RecordsStore

    var body: some View {
        if let program = plan.program, let assignment {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: assignment.dayTitle, note: Text(verbatim: note(assignment)))
                VStack(spacing: 0) {
                    ForEach(assignment.exercises, id: \.exercise.code) { ExerciseRow(item: $0) }
                }
                if program.days.count > 1 {
                    Menu {
                        ForEach(program.days.filter { $0.id != assignment.dayID }) { other in
                            Button(other.title) { plan.chooseDay(other, now: Date()) }
                        }
                    } label: {
                        Text("Выбрать другой день")
                            // Крупный шрифт переносит надпись на две строки, меню само ставит их по центру.
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                }
                delivery
            }
        } else {
            ProblemText("Задание не собралось: проверьте программу.")
        }
    }

    private func note(_ assignment: DayAssignment) -> String {
        if assignment.advisesRest { return "если всё же идёте" }
        if assignment.isLightened { return "веса на сегодня" }
        return readiness == .notCalculated ? "веса без поправки" : "веса по плану"
    }

    private var delivery: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: records.assignmentDelivery.text)
                if records.assignmentDelivery == .queued {
                    Text("Тренировку начинайте на часах, подходы записывают они")
                }
            }
        } icon: {
            Image(systemName: "applewatch")
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.secondaryText)
        .accessibilityElement(children: .combine)
    }
}

/// Упражнение: название, «3 × 5, по плану 100», крупно вес на сегодня.
private struct ExerciseRow: View {
    let item: AssignedExercise

    var body: some View {
        let weight = WeightDisplay(item.weightKg, item.exercise.equipment)
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.exercise.name)
                    .font(.body.weight(.medium))
                Text(verbatim: scheme)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        } trailing: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: weight.value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                if let unit = weight.unit {
                    Text(verbatim: unit)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: PlanText.spoken(item.exercise, sets: item.sets, reps: item.reps,
                                                           weightKg: item.weightKg, planWeightKg: item.planWeightKg)))
    }

    private var scheme: String {
        let plan = WeightDisplay(item.planWeightKg, item.exercise.equipment)
        // У своего веса без груза планового числа нет.
        return "\(item.sets) × \(item.reps)" + (plan.unit == nil ? "" : ", по плану \(plan.value)")
    }
}
