// Раскладка «Программы», «Профиля», анкеты и карточек упражнений: свой заголовок, поля как у «Сегодня»,
// разделы вне карточек. Вид «Панель 2»: docs/design/panel-2.md.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

/// Прокручиваемый экран: между блоками 40.
struct AirScroll<Content: View>: View {
    /// Вкладка: заголовок на той же высоте, что системный у «Сегодня» и «Прогресса»,
    /// иначе при смене вкладки он прыгал бы.
    var isTab = false
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.screenMargin)
                .padding(.top, isTab ? 50 : 12)
                .padding(.bottom, 32)
                .fitsScreenWidth()
        }
        .defaultScrollAnchor(demoAnchor)
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        // Системной полосы у вкладок со своим заголовком нет, и текст шёл бы прямо под часами.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(Theme.background)
        }
    }

    private var demoAnchor: UnitPoint? {
        #if DEBUG
        DemoMode.current?.anchor
        #else
        nil
        #endif
    }
}

/// Название экрана и одна серая строка. Свой, а не системный: серая строка под ним
/// переносится целиком, а место сверху нужно только вкладкам.
struct ScreenHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(verbatim: subtitle)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Раздел: заголовок на фоне, содержимое, серое пояснение под ним.
struct AirSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { SectionTitle(title: title) }
            VStack(alignment: .leading, spacing: 0) { content }
            if let footer { FootnoteText(footer) }
        }
    }
}

struct FootnoteText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Строка на фоне с чертой снизу.
    func airRow() -> some View {
        frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }

    /// Нижняя кнопка на непрозрачном фоне: содержимое под ней не просвечивает.
    func airBottomBar() -> some View {
        background(Theme.background)
    }
}

/// Причина отказа над нижней кнопкой. Шрифт растёт не до конца: системная ошибка записи длинная
/// и на самом крупном закрыла бы весь экран вместе с кнопкой.
struct BottomProblem: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        ProblemText(text)
            .fixedSize(horizontal: false, vertical: true)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// Синяя надпись-кнопка. Область касания задаётся надписи, а не кнопке: снаружи `frame`
/// увеличил бы только место, а нажималась бы по-прежнему одна строка текста.
struct LinkButton: View {
    let title: String
    let alignment: Alignment
    let action: () -> Void

    init(_ title: String, alignment: Alignment = .leading, action: @escaping () -> Void) {
        self.title = title
        self.alignment = alignment
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: alignment)
                .contentShape(Rectangle())
        }
    }
}

/// Поле формы: название слева, значение справа, при очень крупном шрифте под ним.
struct FieldRow<Value: View>: View {
    let title: String
    @ViewBuilder let value: Value

    var body: some View {
        AdaptiveRow {
            Text(verbatim: title)
        } trailing: {
            value
        }
        .padding(.vertical, 6)
        .airRow()
    }
}

extension View {
    /// Выбор из меню в правом краю строки. У системного меню свой отступ в 12, без поправки
    /// значение стояло бы левее чисел соседних строк.
    func fieldMenu() -> some View {
        labelsHidden().fixedSize().padding(.trailing, -12)
    }
}

/// Название, серая подпись и стрелка: вход на другой экран.
struct LinkRow: View {
    let title: String
    var subtitle: String?
    /// Правка открывается листом, и стрелка вправо обещала бы другое.
    var showsChevron = true

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .foregroundStyle(Color.primary)
                if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .airRow()
        .accessibilityElement(children: .combine)
    }
}

/// Выбор одного из нескольких капсулами в столбик. Не переключателем в строку: «Меньше 6 месяцев
/// или был большой перерыв» в треть ширины не помещается.
struct ChoiceList<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value?
    let title: (Value) -> String

    var body: some View {
        VStack(spacing: 8) {
            ForEach(values, id: \.self) { value in
                let isSelected = value == selection
                Button { selection = value } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: title(value))
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(isSelected ? Color.white : Theme.secondaryText)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                            .opacity(isSelected ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(isSelected ? Theme.segment : Theme.segmentTrack,
                                in: RoundedRectangle(cornerRadius: 25, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// Круглые «минус» и «плюс». При удержании повторяются: от грифа до 100 кг это 32 шага.
struct StepButton: View {
    let isUp: Bool
    /// Что меняется, для VoiceOver.
    let label: String
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isUp ? "plus" : "minus")
                .font(.title3.weight(.medium))
                .foregroundStyle(isEnabled ? Color.white : Theme.secondaryText)
                .frame(width: 52, height: 52)
                .background(Theme.quietFill, in: Circle())
                .opacity(isEnabled ? 1 : 0.5)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(Text(verbatim: "\(label), \(isUp ? "больше" : "меньше")"))
    }
}
