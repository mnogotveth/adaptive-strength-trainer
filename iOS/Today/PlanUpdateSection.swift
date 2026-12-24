// Блок «План обновлён» на «Сегодня»: что приложение изменило в программе после тренировки.
// Что показать, решает Shared/Plan/PlanUpdateText.swift.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct PlanUpdateSection: View {
    @Environment(PlanStore.self) private var plan
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let update = plan.planUpdate {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(title: "План обновлён", note: update.dayTitle.map { Text(verbatim: $0) })
                VStack(spacing: 0) {
                    ForEach(update.lines) { UpdateRow(line: $0) }
                }
                // Обе кнопки тихие: главная на экране своя, а изменение уже в силе.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Button("Вернуть") { plan.revertPlanUpdate() }
                        .accessibilityHint("Прежние числа вернутся в программу")
                    Button("Понятно") { plan.dismissPlanUpdate() }
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, 8)
            }
        }
    }
}

/// Упражнение: название, причина, крупно «80 → 82,5».
private struct UpdateRow: View {
    let line: PlanUpdateSummary.Line

    var body: some View {
        AdaptiveRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: line.title)
                    .font(.body.weight(.medium))
                Text(verbatim: line.detail)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
        } trailing: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: line.value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                Text(verbatim: line.unit)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            // Длинной причине есть куда перенестись, а числа должны остаться одной строкой.
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 66)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: line.spoken))
    }
}
