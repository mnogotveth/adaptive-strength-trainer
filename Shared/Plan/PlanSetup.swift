import Foundation

/// Чего не хватает для работы: от этого зависит, какие шаги анкеты показать.
///
/// Анкета и программа лежат в разных файлах, и пропасть может любой из них. Уцелевший
/// документ заново не спрашивается и не перезаписывается: иначе из-за битой анкеты
/// человек потерял бы свои дни и веса.
enum PlanSetup: Sendable, Equatable {
    /// Нет только анкеты: программа цела, её шага нет.
    case profile
    /// Нет только программы: сразу её шаг, но вернуться к полям анкеты можно.
    case program
    case both

    enum Step: Sendable, Equatable {
        case about, experience, program
    }

    /// nil, если всё на месте.
    static func missing(profile: UserProfile?, program: TrainingProgram?) -> PlanSetup? {
        switch (profile, program) {
        case (nil, nil): .both
        case (nil, _): .profile
        case (_, nil): .program
        default: nil
        }
    }

    var steps: [Step] {
        switch self {
        case .profile: [.about, .experience]
        case .program, .both: [.about, .experience, .program]
        }
    }

    var firstStep: Step { self == .program ? .program : .about }
}
