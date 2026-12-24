import Foundation

// Сетка весов штанги.
// Повесить на штангу можно не любой вес, а только «гриф + целое число ступеней»:
// ступень 2,5 кг это по блину 1,25 кг с каждой стороны. Поэтому расчётный вес
// всегда приводится к сетке, и сетка считается от грифа, а не от нуля
// (с грифом 17 кг веса 100 кг на штанге не бывает, бывает 99,5).

enum LoadGrid {
    /// Допуск сравнения, в долях ступени. Нужен только против шума чисел Double:
    /// 62,5 · 0,68 в Double равно 42,49999999999999, а не 42,5, и без допуска
    /// округление вниз дало бы 40 кг вместо 42,5. На настоящие веса не влияет:
    /// 1e-9 ступени это миллиардные доли грамма.
    static let tolerance = 1e-9

    /// Ближайшая ступень, при равенстве лёгкая, не легче грифа.
    /// Равенство решается в пользу лёгкого веса: ошибиться вниз безопаснее, чем вверх.
    static func nearest(_ weight: Double, parameters: LoadParameters) -> Double {
        guard !weight.isNaN else { return weight }
        return self.weight(atStep: nearestStep(weight, parameters: parameters), parameters: parameters)
    }

    /// Ступень не тяжелее weight, не легче грифа.
    static func floor(_ weight: Double, parameters: LoadParameters) -> Double {
        guard !weight.isNaN else { return weight }
        return self.weight(atStep: floorStep(weight, parameters: parameters), parameters: parameters)
    }

    // Ниже работа с номерами ступеней. Номер это целое число, хранится в Double:
    // так не нужен перевод в Int (он аварийно завершает программу на огромных числах),
    // а целые в Double до 2^53 сравниваются точно. Расчёт совета сравнивает именно
    // номера ступеней, а не килограммы: «вес не изменился» это «та же ступень».

    /// Номер ближайшей ступени (0 это гриф). Не число считается грифом.
    static func nearestStep(_ weight: Double, parameters: LoadParameters) -> Double {
        precondition(parameters.isValid, "LoadGrid: неверные параметры")
        let x = (weight - parameters.barWeight) / parameters.plateStep
        guard !x.isNaN else { return 0 }
        // ceil(x − 0,5) вместо round(x): половина уходит вниз, к лёгкому весу.
        return max(0, (x - 0.5 - tolerance).rounded(.up))
    }

    /// Номер самой тяжёлой ступени не тяжелее weight (0 это гриф). Не число считается грифом.
    static func floorStep(_ weight: Double, parameters: LoadParameters) -> Double {
        precondition(parameters.isValid, "LoadGrid: неверные параметры")
        let x = (weight - parameters.barWeight) / parameters.plateStep
        guard !x.isNaN else { return 0 }
        return max(0, (x + tolerance).rounded(.down))
    }

    /// Вес ступени с номером step, кг.
    static func weight(atStep step: Double, parameters: LoadParameters) -> Double {
        parameters.barWeight + step * parameters.plateStep
    }
}
