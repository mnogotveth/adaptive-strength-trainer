// Полоска семи дней на «Сегодня»: число, зона точкой, тренировка кружком.
// Касание выбирает день на графике ниже.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct WeekStrip: View {
    let now: Date
    /// Ключи −6…0. Нет ключа: зоны нет.
    let zones: [Int: ReadinessZone]
    let trainingDays: Set<Int>
    @Binding var selectedDay: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(ReadinessHistory.weekRange, id: \.self) { day in
                    Button { selectedDay = day } label: { cell(day) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: text(day)))
                        .accessibilityAddTraits(day == selectedDay ? .isSelected : [])
                }
            }
            // Семь столбцов крупнее не помещаются, а те же слова есть в строке ниже.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            // Место под строку занято всегда: иначе график сдвигался бы прямо под пальцем.
            Text(verbatim: pastDay.map(text) ?? " ")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                // Эти же слова VoiceOver читает на самом дне.
                .accessibilityHidden(true)
        }
    }

    /// Выбранный прошлый день этой недели.
    private var pastDay: Int? {
        selectedDay.flatMap { $0 < 0 && ReadinessHistory.weekRange.contains($0) ? $0 : nil }
    }

    private func text(_ day: Int) -> String {
        TodayPanel.dayText(day == 0 ? "Сегодня" : DayName.day(DayName.date(day, from: now)),
                           zone: zones[day], hasTraining: trainingDays.contains(day))
    }

    private func cell(_ day: Int) -> some View {
        let date = DayName.date(day, from: now)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 3) {
            Text(verbatim: DayName.weekday(date))
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
            Text(verbatim: String(ReadinessModel.calendarNow().component(.day, from: date)))
                .font(.body.weight(.medium).monospacedDigit())
                .frame(minWidth: 32, minHeight: 32)
                .background(trainingDays.contains(day) ? Color.white.opacity(0.14) : .clear, in: Circle())
            Circle()
                .fill(zones[day].map(Theme.zone) ?? Color.white.opacity(0.2))
                .frame(width: 6, height: 6)
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(fill(day), in: shape)
        // Рамка обводит сегодня, а не выбранный день: от неё отсчитывается вся полоска.
        .overlay { if day == 0 { shape.strokeBorder(Theme.accent, lineWidth: 1) } }
        .contentShape(Rectangle())
    }

    private func fill(_ day: Int) -> Color {
        if day == 0 { return Theme.accent.opacity(0.14) }
        return day == selectedDay ? Theme.quietFill : .clear
    }
}
