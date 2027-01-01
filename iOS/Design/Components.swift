// Общие детали экранов: карточка, кнопки, заголовок раздела, крупный вес, шкала готовности,
// строка упражнения, строка ошибки.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

/// Карточка: содержимое слева, без тени и рамки.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.cardPadding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }
}

extension View {
    /// Содержимое вертикальной прокрутки ровно по ширине экрана. Ставится последним, на всё содержимое.
    ///
    /// Размер текста округляется вверх, и строка бывает на треть пункта шире отведённого места.
    /// Без нижней границы 0 эта треть расширяла всё содержимое, оно становилось шире окна
    /// прокрутки, и экран ездил вбок (iPhone 15, iOS 18.4.1, 26.12.2026).
    func fitsScreenWidth() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// Прокручиваемый экран из карточек.
struct CardScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.cardSpacing) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .fitsScreenWidth()
        }
        .background(Theme.background)
    }
}

/// Главная кнопка экрана. На экране она не больше чем одна.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            // Недоступная кнопка серая, а не бледно-синяя: её надпись остаётся читаемой.
            .foregroundStyle(isEnabled ? .white : Theme.secondaryText)
            .capsuleButton(fill: isEnabled ? Theme.button : Theme.quietFill, isPressed: configuration.isPressed)
    }
}

/// Второстепенная кнопка: та же капсула без цвета, чтобы главная оставалась одна.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .capsuleButton(fill: Theme.quietFill, isPressed: configuration.isPressed)
    }
}

private extension View {
    func capsuleButton(fill: Color, isPressed: Bool) -> some View {
        padding(.horizontal, 22)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(isPressed ? 0.8 : 1)
    }
}

/// Заголовок раздела на фоне, вне карточки; справа необязательная серая подпись.
struct SectionTitle: View {
    let title: String
    var note: Text?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // При очень крупном шрифте подпись под заголовком, иначе обоим не хватит ширины.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(verbatim: title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let note {
                note
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

/// Нижняя полоса с главной кнопкой и причиной, почему она пока недоступна.
struct BottomBar: View {
    let title: String
    let reason: String?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let reason {
                Text(verbatim: reason)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            Button(title, action: action)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(reason != nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }
}

/// Переключатель капсулой: показатель, упражнение, день программы. До трёх вариантов делят
/// ширину поровну. Если их больше или названия не помещаются, он прокручивается вбок:
/// сжатое до многоточия название не прочитать.
struct SegmentSwitch<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String
    /// Для VoiceOver, если на экране сокращение.
    var spokenTitle: ((Item) -> String)?

    var body: some View {
        Group {
            if items.count <= 3 {
                ViewThatFits(in: .horizontal) {
                    row(isEqualWidth: true)
                    scrollingRow
                }
            } else {
                scrollingRow
            }
        }
        .background(Theme.segmentTrack, in: Capsule())
        .clipShape(Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var scrollingRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) { row(isEqualWidth: false) }
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
                // Выбор меняется и снаружи: новый день программы появляется справа, за краем.
                .onChange(of: selection) { _, item in proxy.scrollTo(item, anchor: .center) }
        }
    }

    private func row(isEqualWidth: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button { selection = item } label: {
                    Text(verbatim: title(item))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(item == selection ? .white : Theme.secondaryText)
                        .padding(.horizontal, isEqualWidth ? 4 : 18)
                        .frame(maxWidth: isEqualWidth ? .infinity : nil, minHeight: 44)
                        .background(item == selection ? Theme.segment : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: (spokenTitle ?? title)(item)))
                .accessibilityAddTraits(item == selection ? .isSelected : [])
            }
        }
        .padding(3)
    }
}

/// Крупное число с маленькой единицей: читается с метра, цифры не прыгают по ширине.
struct BigNumber: View {
    let value: String
    var unit: String?
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: value)
                .font(.system(size: size, weight: .semibold).monospacedDigit())
            if let unit {
                Text(verbatim: unit)
                    .font(.body)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

/// Вес упражнения крупно. «Свой вес» это слова: размером с число они вытеснили бы название.
struct WeightNumber: View {
    let weight: WeightDisplay

    var body: some View {
        if let unit = weight.unit {
            BigNumber(value: weight.value, unit: unit)
        } else {
            Text(verbatim: weight.value)
                .font(.title3.weight(.semibold))
        }
    }
}

/// Название слева, числа справа; при очень крупном шрифте в столбик, чтобы ничего не обрезать.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 12) {
                leading
                Spacer(minLength: 8)
                trailing
            }
        }
    }
}

/// Упражнение программы: название, «3 × 8», крупно вес. Для VoiceOver одна фраза.
struct ExerciseLine: View {
    let exercise: TrainingExercise
    let sets: Int
    let reps: Int
    let weightKg: Double
    let planWeightKg: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: exercise.name)
                    .font(.headline)
                Text(verbatim: "\(sets) × \(reps)")
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        } trailing: {
            // В столбике всё у левого края, в строке числа у правого.
            VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                WeightNumber(weight: WeightDisplay(weightKg, exercise.equipment))
                if weightKg < planWeightKg {
                    Text(verbatim: "по плану \(WeightDisplay(planWeightKg, exercise.equipment).text)")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: PlanText.spoken(exercise, sets: sets, reps: reps,
                                                           weightKg: weightKg, planWeightKg: planWeightKg)))
    }
}

/// Стрелка в конце строки, которая открывает другой экран.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            .accessibilityHidden(true)
    }
}

/// Шкала готовности: три отрезка, текущая зона залита, остальные бледные.
/// Ни процентов, ни доли: расчёт даёт зону, а не число. Слово всегда пишется рядом,
/// поэтому сама шкала от VoiceOver скрыта.
struct ZoneScale: View {
    let zone: ReadinessZone?

    var body: some View {
        HStack(spacing: 6) {
            // От красной к зелёной: «лучше» справа, как на обычной шкале.
            ForEach([ReadinessZone.red, .yellow, .green], id: \.self) { item in
                Capsule()
                    .fill(Theme.zone(item))
                    .opacity(item == zone ? 1 : 0.2)
                    .frame(height: 12)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Ошибка: значок и слова обычным цветом. Красный занят зоной готовности.
struct ProblemText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                // Именно цвет: иерархический .secondary в строке списка берёт оттенок акцента.
                .foregroundStyle(Theme.secondaryText)
                .accessibilityLabel("Внимание")
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
