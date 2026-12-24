// Цвета, кнопки и общие детали экранов часов. Вид «Панель 2»: docs/design/panel-2.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

/// Значения из `iOS/Design/Theme.swift`: менять вместе. Общего файла нет намеренно:
/// в Shared только Foundation, а новая общая папка ради нескольких цветов не нужна.
enum WatchTheme {
    /// Линия пульса, показатели в норме, выбранное колёсико.
    static let accent = color(0x5AAAFF)
    /// Главная кнопка. Темнее, чем accent: белая надпись на accent читалась бы плохо.
    static let button = color(0x1F6FEB)
    static let quietFill = Color.white.opacity(0.13)
    /// Рамка колёсика, которое сейчас не крутят.
    static let frame = color(0x3A3B40)
    static let secondaryText = color(0x9BA1AA)
    /// Только ошибки и «Завершить».
    static let danger = zone(.red)
    static let warning = zone(.yellow)
    static let good = zone(.green)

    /// Нажимают в зале, не глядя и потными руками: меньше 44 пунктов нельзя.
    static let buttonHeight: CGFloat = 44
    /// Отступ главной кнопки от нижнего края экрана. Безопасная область внизу (около
    /// 19 пунктов на 40 мм) отдана содержимому: полукруглые края кнопки повторяют скругление экрана.
    static let bottomInset: CGFloat = 4
    /// Сколько нижние кнопки не нажимаются после появления экрана. Кнопки соседних экранов стоят
    /// на одном месте, а экраны сменяются мгновенно: второе касание двойного попало бы в чужую
    /// кнопку. Дороже всего это в подписи, где касание сразу сохраняет запас, эталон исследования.
    static let doubleTapPause = Duration.seconds(1)
    /// Отступ текста от края: кнопки шире, их края и так скруглены.
    static let textInset: CGFloat = 8

    static func zone(_ zone: ReadinessZone) -> Color {
        switch zone {
        case .green: color(0x4CC98A)
        case .yellow: color(0xF2BE4A)
        case .red: color(0xF0746A)
        }
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Числа: цифры не прыгают по ширине.
    static func number(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold).monospacedDigit()
    }
}

/// Кнопка капсулой. Главная на экране одна, остальные тихие.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case main, quiet, danger }

    var kind = Kind.main
    var minHeight = WatchTheme.buttonHeight
    @Environment(\.isEnabled) private var isEnabled
    /// Рука опущена (Always On): яркая заливка светила бы на весь зал и ела заряд.
    @Environment(\.isLuminanceReduced) private var isDimmed

    private var shownKind: Kind { isEnabled && !isDimmed ? kind : .quiet }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(!isEnabled || isDimmed ? WatchTheme.secondaryText : kind == .danger ? .black : .white)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }

    private var fill: Color {
        switch shownKind {
        case .main: WatchTheme.button
        case .quiet: WatchTheme.quietFill
        case .danger: WatchTheme.danger
        }
    }
}

/// Мягкий свет сверху: цвет дня или состояния. Только при поднятой руке.
private struct TopGlow: View {
    let color: Color
    @Environment(\.isLuminanceReduced) private var isDimmed

    var body: some View {
        if !isDimmed {
            EllipticalGradient(colors: [color.opacity(0.42), color.opacity(0)], center: .top,
                               startRadiusFraction: 0, endRadiusFraction: 1)
                .frame(height: 120)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
    }
}

/// Кнопки оживают через `WatchTheme.doubleTapPause` после появления, до этого серые. Отсчёт свой у
/// каждого показа: вернулись из вопроса, значит, пауза идёт заново.
private struct DoubleTapGuard: ViewModifier {
    @State private var isReady = false

    func body(content: Content) -> some View {
        content
            .disabled(!isReady)
            .task {
                isReady = false
                // Прерванное ожидание (экран ушёл) кнопки не включает.
                guard (try? await Task.sleep(for: WatchTheme.doubleTapPause)) != nil else { return }
                isReady = true
            }
    }
}

/// Экран без прокрутки: содержимое сверху, кнопка прижата к низу.
struct FixedScreen<Content: View, Bottom: View>: View {
    var alignment = HorizontalAlignment.center
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom

    var body: some View {
        VStack(spacing: 4) {
            VStack(alignment: alignment, spacing: 2) { content }
                // minHeight 0: содержимое, которому тесно, не сдвигает кнопку с её места.
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                       alignment: alignment == .leading ? .leading : .center)
                .padding(.horizontal, WatchTheme.textInset - 4)
            VStack(spacing: 4) { bottom }
                .guardedFromDoubleTap()
        }
        .padding(.horizontal, 4)
        .padding(.bottom, WatchTheme.bottomInset)
        .ignoresSafeArea(edges: .bottom)
    }
}

extension View {
    /// Для кнопок внизу экрана. `FixedScreen` и `pinnedButton` ставят защиту сами.
    func guardedFromDoubleTap() -> some View {
        modifier(DoubleTapGuard())
    }

    func topGlow(_ color: Color?) -> some View {
        background(alignment: .top) {
            if let color { TopGlow(color: color) }
        }
    }

    /// Кнопка под прокруткой: видна всегда, содержимое уходит под неё.
    func pinnedButton<Bottom: View>(_ kind: CapsuleButtonStyle.Kind = .main, @ViewBuilder _ bottom: () -> Bottom) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            bottom()
                .buttonStyle(CapsuleButtonStyle(kind: kind))
                .guardedFromDoubleTap()
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .padding(.bottom, WatchTheme.bottomInset)
                .background(.black)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    /// Занимает свободное место слева от часов: на 40 мм это лишняя строка.
    func besideClock() -> some View {
        padding(.top, -18)
    }
}

/// Круглая кнопка слева вверху. Своя, потому что системная залита акцентом, а яркая
/// заливка оставлена главной кнопке.
struct CornerButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(WatchTheme.quietFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label))
    }
}

/// Значок, крупные слова и пояснение посередине: «План выполнен», «Записано», «Плана нет».
struct StateHeader: View {
    let systemImage: String
    let color: Color
    let title: String
    var note: String?

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(color)
                .frame(height: 30)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let note {
                Text(verbatim: note)
                    .font(.system(size: 13))
                    .foregroundStyle(WatchTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// Вопрос перед необратимым действием. Свой экран вместо системного окна: ему нужны те же
/// капсулы и такие же крупные кнопки, как на остальных экранах.
struct ConfirmScreen: View {
    let question: String
    let destructive: String
    let cancel: String
    let confirm: () -> Void
    let dismiss: () -> Void

    var body: some View {
        FixedScreen {
            Text(verbatim: question)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        } bottom: {
            Button(destructive, role: .destructive) {
                // Сначала закрыть вопрос: если действие не удалось, ошибка видна на экране под ним.
                dismiss()
                confirm()
            }
                .buttonStyle(CapsuleButtonStyle(kind: .danger))
            Button(cancel, role: .cancel, action: dismiss)
                .buttonStyle(CapsuleButtonStyle(kind: .quiet))
        }
    }
}

/// Сообщение: значок и слова. Красный только у ошибки.
struct MessageLine: View {
    let text: String
    var isError = false

    var body: some View {
        Label {
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(isError ? WatchTheme.danger : WatchTheme.warning)
        }
        .font(.footnote)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum WorkoutText {
    /// Пульс для экрана: целое число или прочерк, пока замеров нет.
    static func heartRate(_ bpm: Double?) -> String {
        guard let bpm, bpm.isFinite else { return "--" }
        return String(Int(bpm.rounded()))
    }

    /// Вес по номеру шага сетки упражнения.
    static func weight(step: Int, _ exercise: TrainingExercise) -> WeightDisplay {
        WeightDisplay(exercise.weightGrid.kg(step: step), exercise.equipment)
    }

    static func tempo(_ level: TempoLevel) -> String? {
        switch level {
        case .steady: nil
        case .slowing: "темп падал"
        case .strongSlowing: "темп сильно упал"
        }
    }

    static func reps(_ count: Int) -> String {
        "\(count) " + PlanText.plural(count, "повторение", "повторения", "повторений")
    }
}

struct HeartRateLabel: View {
    let bpm: Double?

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "heart.fill")
                .imageScale(.small)
            Text(verbatim: WorkoutText.heartRate(bpm))
                .monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm == nil ? Text("Пульса нет") : Text(verbatim: "Пульс \(WorkoutText.heartRate(bpm))"))
    }
}

/// Название и вес одной строкой. Не помещается: сначала шрифт мельче, потом без повторений,
/// потом сокращается название. Вес виден всегда.
struct NameAndLoad: View {
    let name: String
    /// «102,5 кг × 12».
    let load: String
    /// То же без повторений; nil, если короче некуда.
    var shortLoad: String?
    var weight = Font.Weight.regular

    private static let size: CGFloat = 15
    private static let smallSize: CGFloat = 12

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(Self.size, load).fixedSize()
            row(Self.smallSize, load).fixedSize()
            if let shortLoad {
                row(Self.size, shortLoad).fixedSize()
                row(Self.smallSize, shortLoad).fixedSize()
            }
            row(Self.smallSize, shortLoad ?? load)
        }
    }

    private func row(_ size: CGFloat, _ load: String) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: name)
            Text(verbatim: load)
                .fixedSize()
        }
        .lineLimit(1)
        .font(.system(size: size, weight: weight))
    }
}

/// Число крупно, «кг» мелко. «Свой вес» это слова, им хватает размера поменьше.
struct WeightLabel: View {
    let weight: WeightDisplay
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: weight.value)
                .font(.number(weight.unit == nil ? size * 0.55 : size))
            if let unit = weight.unit {
                Text(verbatim: unit)
                    .font(.system(size: max(size * 0.36, 11)))
                    .foregroundStyle(WatchTheme.secondaryText)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: weight.spoken))
    }
}
