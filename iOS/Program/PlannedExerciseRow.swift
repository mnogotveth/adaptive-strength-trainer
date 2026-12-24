// Строка упражнения в дне программы: название открывает технику, числа выбираются касанием,
// остальное в меню. Панель с «минус» и «плюс» для выбранного числа рядом.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct PlannedExerciseRow<MenuItems: View>: View {
    let item: PlannedExercise
    /// Выбранное число этой строки.
    let selected: PlanNumber?
    let onSelect: (PlanNumber) -> Void
    let onStep: (PlanNumber, Bool) -> Void
    let onOpenTechnique: () -> Void
    @ViewBuilder let menu: MenuItems
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: onOpenTechnique) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.exercise.name)
                            .font(.headline)
                        Text(verbatim: "запас \(item.targetReserve.code)")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "\(item.exercise.name), запас повторений \(item.targetReserve.code)"))
                .accessibilityHint("Открывает технику")
                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "\(item.exercise.name), действия"))
            }
            numbers
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }

    @ViewBuilder
    private var numbers: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) { buttons }
        } else {
            HStack(spacing: 8) { buttons }
        }
    }

    private var buttons: some View {
        ForEach(PlanNumber.allCases, id: \.self) { number in
            Button { onSelect(number) } label: {
                PlanNumberText(item: item, number: number, size: 28)
                    .foregroundStyle(number == selected ? Theme.accent : Color.white)
                    .fixedSize()
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: number.title(item.exercise)))
            .accessibilityValue(Text(verbatim: item.spoken(number)))
            .accessibilityAddTraits(number == selected ? .isSelected : [])
            // С VoiceOver число меняется прямо здесь, искать панель внизу не нужно.
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: onStep(number, true)
                case .decrement: onStep(number, false)
                @unknown default: break
                }
            }
        }
    }
}

/// Число плана с единицей; цифры перекатываются.
struct PlanNumberText: View {
    let item: PlannedExercise
    let number: PlanNumber
    @ScaledMetric private var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(item: PlannedExercise, number: PlanNumber, size: CGFloat) {
        self.item = item
        self.number = number
        _size = ScaledMetric(wrappedValue: size, relativeTo: .title)
    }

    var body: some View {
        let shown = item.display(number)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let unit = shown.unit {
                Text(verbatim: shown.value)
                    .font(.system(size: size, weight: .semibold).monospacedDigit())
                    .contentTransition(reduceMotion ? .identity : .numericText())
                Text(verbatim: unit)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                // «Свой вес» это слова: размером с число они не поместились бы в треть строки.
                Text(verbatim: shown.value)
                    .font(.title3.weight(.semibold))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: shown.value)
    }
}

/// Панель внизу экрана: выбранное число крупно, «минус» и «плюс».
struct PlanNumberPanel: View {
    let item: PlannedExercise
    let number: PlanNumber
    let onStep: (Bool) -> Void
    let onType: () -> Void

    var body: some View {
        let title = number.title(item.exercise)
        VStack(spacing: 4) {
            Text(verbatim: title)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                // То же название читают кнопки.
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                StepButton(isUp: false, label: title, isEnabled: item.stepped(number, up: false) != nil) { onStep(false) }
                Group {
                    if number == .weight {
                        Button(action: onType) {
                            HStack(spacing: 10) {
                                PlanNumberText(item: item, number: number, size: 34)
                                Image(systemName: "keyboard")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.accent)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: "Ввести вес числом, сейчас \(item.spoken(number))"))
                    } else {
                        PlanNumberText(item: item, number: number, size: 34)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: item.spoken(number)))
                    }
                }
                .fixedSize()
                .frame(maxWidth: .infinity)
                StepButton(isUp: true, label: title, isEnabled: item.stepped(number, up: true) != nil) { onStep(true) }
            }
        }
        // Число уже есть в строке, а во весь экран панель закрыла бы саму строку.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(16)
        .background(Theme.quietFill, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
        .background(Theme.background, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }
}
