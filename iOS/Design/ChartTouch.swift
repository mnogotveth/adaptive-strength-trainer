// Касание графика: одно и то же на «Сегодня» и на «Прогрессе».
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import Charts
import SwiftUI

extension View {
    /// Отдаёт положение пальца в единицах оси X. График без осей и занимает всю ширину.
    func chartTouch(domain: ClosedRange<Double>, _ choose: @escaping (Double) -> Void) -> some View {
        modifier(ChartTouch(domain: domain, choose: choose))
    }
}

private struct ChartTouch: ViewModifier {
    let domain: ClosedRange<Double>
    let choose: (Double) -> Void
    /// Положение пальца; после отпускания nil, а выбор остаётся.
    @State private var touch: Double?
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Ведение пальцем вбок и удержание. Короткое касание этот способ не замечает
            // (проверено в симуляторе), поэтому рядом отдельный жест. chartOverlay с жестом
            // не подходит: он закрыл бы собой ведение. DragGesture забрал бы прокрутку экрана.
            .chartXSelection(value: $touch)
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard width > 0 else { return }
                // Осей нет, график занимает всю ширину: доля ширины это доля оси X.
                let share = tap.location.x / width
                choose(domain.lowerBound + share * (domain.upperBound - domain.lowerBound))
            })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: touch) { _, x in
                if let x { choose(x) }
            }
    }
}

/// Выбранная точка: светится, вокруг чёрный зазор, чтобы линия в неё не втекала.
struct SelectedChartDot: View {
    var color = Theme.accent

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .padding(3)
            .background(.black, in: Circle())
            .shadow(color: color.opacity(0.8), radius: 9)
    }
}
