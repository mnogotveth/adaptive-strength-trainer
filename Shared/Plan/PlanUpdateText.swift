import Foundation

/// Блок «План обновлён» на «Сегодня»: что изменилось и почему.
struct PlanUpdateSummary: Sendable, Equatable {
    struct Line: Sendable, Equatable, Identifiable {
        let id: UUID
        /// «Присед»
        let title: String
        /// «было легко», «не хватило 3 повторений»
        let detail: String
        /// «80 → 82,5» или «8 → 9»
        let value: String
        /// «кг» или «повт.»
        let unit: String
        /// Для VoiceOver: стрелка вслух не читается.
        let spoken: String
    }

    /// Название дня, если все изменения в нём. nil: дней несколько, и день назван в строках.
    let dayTitle: String?
    let lines: [Line]

    /// nil, если показывать нечего. Изменение, поверх которого пользователь поправил план,
    /// не показывается: в программе стоит уже другое число.
    init?(_ changes: [PlanChange], in program: TrainingProgram) {
        let days = program.days.map { day in
            (title: day.title, items: day.exercises.compactMap { item in
                changes.first { $0.id == item.id && $0.new == item.load }.map { (item: item, change: $0) }
            })
        }.filter { !$0.items.isEmpty }
        guard let first = days.first else { return nil }
        dayTitle = days.count == 1 ? first.title : nil
        lines = days.flatMap { day in
            day.items.map { Line($0.change, name: $0.item.exercise.name, dayTitle: days.count == 1 ? nil : day.title) }
        }
    }
}

private extension PlanUpdateSummary.Line {
    init(_ change: PlanChange, name: String, dayTitle: String?) {
        let (old, new) = (change.old, change.new)
        let reason = switch change.reason {
        case .easier: "было легко"
        case .harder: "было тяжело"
        case .missedReps:
            "не хватило \(change.missedReps) \(PlanText.plural(change.missedReps, "повторения", "повторений", "повторений"))"
        case .lastSet: "по последнему подходу"
        }
        var details = [dayTitle, reason].compactMap { $0 }
        let from: String, to: String, spokenTo: String
        if new.weightKg != old.weightKg {
            (from, to, unit) = (WeightText.kilograms(old.weightKg), WeightText.kilograms(new.weightKg), "кг")
            spokenTo = PlanText.spokenKilograms(new.weightKg)
            // Вместе с весом меняются и повторения: число в программе не должно удивить.
            if new.reps != old.reps {
                details.append("повторений \(new.reps)")
            }
        } else {
            (from, to, unit) = (String(old.reps), String(new.reps), "повт.")
            spokenTo = "\(new.reps) \(PlanText.plural(new.reps, "повторение", "повторения", "повторений"))"
        }
        id = change.id
        title = name
        detail = details.joined(separator: ", ")
        value = "\(from) → \(to)"
        spoken = "\(name): было \(from), стало \(spokenTo), \(detail)"
    }
}
