// Цвета и размеры приложения в одном месте. Вид «Панель 2»: docs/design/panel-2.md.
// Цвета заданы кодом, а не каталогом ресурсов: их видно в тексте и легко сверить с таблицей.
// Светлой темы нет: приложение всегда тёмное, это задаёт UIUserInterfaceStyle в iOS/Info.plist.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

enum Theme {
    static let background = Color.black
    static let card = Color.white.opacity(0.05)
    /// Контраст с фоном 8,1 : 1.
    static let secondaryText = color(0x9BA1AA)
    /// Линии графиков, выбранная вкладка, ссылки.
    static let accent = color(0x5AAAFF)
    /// Главная кнопка. Темнее, чем accent: белая надпись на accent читалась бы плохо
    /// (2,4 : 1), а здесь контраст 4,6 : 1.
    static let button = color(0x1F6FEB)
    /// Второстепенная и выключенная кнопка.
    static let quietFill = Color.white.opacity(0.1)
    /// Выбранная часть переключателя и его подложка.
    static let segment = color(0x3A3B40)
    static let segmentTrack = Color.white.opacity(0.07)
    static let separator = Color.white.opacity(0.09)

    /// Поле экрана по бокам: такое же у системного крупного заголовка, и он его не меняет.
    static let screenMargin: CGFloat = 16
    static let cardCorner: CGFloat = 32
    static let cardPadding: CGFloat = 22
    static let cardSpacing: CGFloat = 12
    static let buttonHeight: CGFloat = 56

    /// Цвет зоны. Зона при этом всегда названа словом: часть людей плохо различает
    /// красный и зелёный. Контраст с фоном от 7,4 : 1, поэтому им можно писать и слово.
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

extension View {
    /// Наш фон под системной формой или списком. Цвет строк задаётся отдельно, `themedRows()`:
    /// `listRowBackground` действует только на содержимое списка.
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
    }

    func themedRows() -> some View {
        listRowBackground(Theme.card)
    }
}
