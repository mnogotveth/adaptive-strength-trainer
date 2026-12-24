// Поля анкеты: общие для первого запуска и для правки в профиле.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI
import UIKit

/// То, что введено в поля. Числа хранятся текстом: поле может быть пустым или
/// недописанным, а в UserProfile попадает только проверенное.
struct ProfileDraft: Equatable {
    var height = ""
    var weight = ""
    var birthYear = ""
    var sex = Sex.notSpecified
    // Без выбора по умолчанию: опыт и цель задают программу, угадывать их нельзя.
    var experience: TrainingExperience?
    var goal: TrainingGoal?

    init() {}

    init(_ profile: UserProfile) {
        height = String(profile.heightCm)
        weight = WeightText.kilograms(profile.bodyWeightKg)
        birthYear = String(profile.birthYear)
        sex = profile.sex
        experience = profile.experience
        goal = profile.goal
    }

    /// Чего не хватает на шаге «О себе», или nil.
    func aboutError(currentYear: Int) -> String? {
        guard let height = Self.integer(height) else { return "Укажите рост целым числом" }
        guard let weight = WeightText.parse(weight) else { return "Укажите вес тела" }
        guard let year = Self.integer(birthYear) else { return "Укажите год рождения" }
        // Опыт и цель на границы не влияют, здесь подставлены любые.
        return UserProfile(heightCm: height, bodyWeightKg: weight, birthYear: year, sex: sex,
                           experience: .novice, goal: .general).inputError(currentYear: currentYear)
    }

    var experienceError: String? {
        if experience == nil { return "Выберите опыт" }
        return goal == nil ? "Выберите цель" : nil
    }

    func profile(currentYear: Int) -> UserProfile? {
        guard aboutError(currentYear: currentYear) == nil, let experience, let goal,
              let height = Self.integer(height), let weight = WeightText.parse(weight),
              let year = Self.integer(birthYear) else { return nil }
        return UserProfile(heightCm: height, bodyWeightKg: weight, birthYear: year, sex: sex,
                           experience: experience, goal: goal)
    }

    private static func integer(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces))
    }

    static var currentYear: Int {
        Calendar(identifier: .gregorian).component(.year, from: Date())
    }
}

struct AboutFields: View {
    @Binding var draft: ProfileDraft
    /// nil: заголовок уже есть у экрана.
    var title: String?

    var body: some View {
        AirSection(title: title, footer: "Эти данные описывают участника исследования и на веса не влияют.") {
            field("Рост, см", text: $draft.height, keyboard: .numberPad)
            field("Вес тела, кг", text: $draft.weight, keyboard: .decimalPad)
            field("Год рождения", text: $draft.birthYear, keyboard: .numberPad)
            FieldRow(title: "Пол") {
                Picker("Пол", selection: $draft.sex) {
                    ForEach(Sex.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                }
                .fieldMenu()
            }
        }
    }

    private func field(_ title: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        FieldRow(title: title) {
            FieldInput(title: title, text: text, keyboard: keyboard)
        }
    }
}

private struct FieldInput: View {
    let title: String
    @Binding var text: String
    let keyboard: UIKeyboardType
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TextField("не указан", text: $text)
            .keyboardType(keyboard)
            // При очень крупном шрифте поле стоит под названием, у того же левого края.
            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            .monospacedDigit()
            .fontWeight(.semibold)
            .frame(minHeight: 44)
            .accessibilityLabel(Text(verbatim: title))
    }
}

struct ExperienceFields: View {
    @Binding var draft: ProfileDraft

    var body: some View {
        AirSection(title: "Опыт силовых тренировок") {
            ChoiceList(values: TrainingExperience.allCases, selection: $draft.experience, title: \.title)
        }
        AirSection(title: "Цель") {
            ChoiceList(values: TrainingGoal.allCases, selection: $draft.goal, title: \.title)
        }
    }
}

extension View {
    /// Кнопка «Готово» над клавиатурой: у цифровой клавиатуры нет своей клавиши ввода.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
    }
}
