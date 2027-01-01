import Foundation

// Текст совета для экрана.
// Две-три короткие фразы: причина, действие, при необходимости готовность.
// Числа: String(format:) без локали даёт точку, её меняем на запятую (русская запись).

extension LoadAdvice {
    /// Текст для экрана, например «Запас больше цели. Вес больше: 105 кг.»
    var text: String {
        let reasonText = switch reason {
        case .onTarget: "Запас в цели."
        case .easier: "Запас больше цели."
        case .harder: "Запас меньше цели."
        case .missedReps: "Недоделано повторений: \(missedReps)."
        case .unclear: "Недоделано повторений: \(missedReps), а запас 3+. Проверьте отметку."
        }
        guard changesWeight else {
            // Вес не советовали, поэтому и не называем: «0 кг» у своего веса сбивает с толку.
            let reps = switch action {
            case .raiseReps: "Повторений больше: \(repTarget)."
            case .lowerReps: "Повторений меньше: \(repTarget)."
            case .keep, .raiseWeight, .lowerWeight: "Повторений столько же: \(repTarget)."
            }
            return "\(reasonText) \(reps)"
        }
        // В действии показывается плановый вес: это то, что запомнит программа.
        let plan = WeightText.kilograms(planWeight)
        let actionText = switch action {
        case .keep: "Вес тот же: \(plan) кг."
        case .raiseWeight: "Вес больше: \(plan) кг."
        case .lowerWeight: "Вес меньше: \(plan) кг."
        case .raiseReps: "Вес тот же: \(plan) кг, повторений больше: \(repTarget)."
        case .lowerReps: "Вес тот же: \(plan) кг, повторений меньше: \(repTarget)."
        }
        var parts = [reasonText, actionText]
        if weight < planWeight {
            parts.append("С учётом готовности: \(WeightText.kilograms(weight)) кг.")
        }
        return parts.joined(separator: " ")
    }
}

extension LoadAdvice {
    /// Изменение веса для карточки на часах: «+2,5 кг, было легко», «−12,5 кг, недоделано 2».
    /// nil, если предложен прежний вес. У своего веса вместо килограммов повторения:
    /// больше на карточке их изменение объяснить нечем.
    func changeText(offeredWeight: Double) -> String? {
        guard changesWeight else {
            let difference = repTarget - targetReps
            if difference > 0 { return "+\(difference) повт., было легко" }
            if difference < 0 {
                return "−\(-difference) повт., " + (missedReps > 0 ? "недоделано \(missedReps)" : "было тяжело")
            }
            return nil
        }
        let difference = offeredWeight - baseWeight
        if difference > 0 { return "+\(WeightText.kilograms(difference)) кг, было легко" }
        if difference < 0 {
            return "−\(WeightText.kilograms(-difference)) кг, " + (missedReps > 0 ? "недоделано \(missedReps)" : "было тяжело")
        }
        return nil
    }

    /// Весь совет одной строкой: `text` занимает на часах 40 мм три.
    ///
    /// - Parameter offeredWeight: вес, который предложен на самом деле. Он может быть меньше
    ///   planWeight (облегчённый день, потолок колёсика), и разница считается до него:
    ///   строка не должна обещать килограммы, которых на экране нет.
    func shortText(offeredWeight: Double, isHeldByReadiness: Bool) -> String {
        if isHeldByReadiness {
            return changesWeight ? "Облегчённый день: вес не повышаем" : "Облегчённый день: повторения не добавляем"
        }
        let cause = missedReps > 0 ? "Недоделано \(missedReps)" : "Было тяжело"
        let difference = offeredWeight - baseWeight
        if difference > 0 { return "Было легко: +\(WeightText.kilograms(difference)) кг" }
        if difference < 0 { return "\(cause): −\(WeightText.kilograms(-difference)) кг" }
        // Со штангой это всегда одно повторение, у своего веса снять могут и больше.
        let reps = abs(repTarget - targetReps)
        let repsText = "\(reps) \(PlanText.plural(reps, "повторение", "повторения", "повторений"))"
        return switch action {
        case .keep where reason == .unclear: "Недоделано \(missedReps) при запасе 3+"
        case .raiseReps: "Было легко: +\(repsText)"
        case .lowerReps: "\(cause): −\(repsText)"
        case .keep where !changesWeight:
            reason == .onTarget ? "Запас в цели, повторений столько же" : "Повторений столько же"
        case .keep where reason == .onTarget: "Запас в цели, вес тот же"
        case .keep, .raiseWeight, .lowerWeight: "Вес тот же"
        }
    }
}
