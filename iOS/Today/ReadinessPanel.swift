// Готовность на «Сегодня»: либо зона с причиной и показателями, либо карточка, почему зоны нет.
// Состояние и слова выбирает Shared/Readiness/TodayPanel.swift.
// Собирается в Xcode 16.4; на устройстве проверено только то, что записано в docs/STATUS.md.

import SwiftUI

struct ReadinessPanel: View {
    let panel: TodayPanel
    let assignment: DayAssignment?
    let now: Date
    let calculate: () -> Void
    @Environment(ReadinessModel.self) private var model

    var body: some View {
        switch panel {
        case .zone(let zone):
            if let result = model.outcome?.result {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink { ReadinessScreen() } label: {
                        ZoneSummary(zone: zone, result: result, weightText: weightText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Открывает подробности")
                    freshness(alignment: .leading)
                    refreshState
                }
            }
        case .notCalculated:
            StatusCard("Узнаем, как вы восстановились",
                       "Нужен доступ к пульсу, вариабельности и сну в «Здоровье». Пока веса без поправки.") {
                Button("Рассчитать готовность", action: calculate)
                    .buttonStyle(PrimaryButtonStyle())
            }
        case .loading:
            StatusCard("Считаем готовность", loadingText) { ProgressBar(progress: model.progress) }
        case let .early(zone, days, required):
            // Без свечения верха и с пометкой: вид спокойнее, чем у готовой зоны.
            if let early = model.outcome?.early {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink { ReadinessScreen() } label: {
                        ZoneSummary(zone: zone, result: early, weightText: EarlyReadinessText.weights,
                                    mark: EarlyReadinessText.mark, parameters: .early)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Открывает подробности")
                    DayCounter(days: days, required: required)
                        // Черты показателей выше похожи на деления счётчика: отодвинут, чтобы не слились.
                        .padding(.top, 8)
                    Text(verbatim: EarlyReadinessText.progress(days: days, required: required).keepingUnits)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                    freshness(alignment: .leading)
                    refreshState
                }
            }
        case let .gathering(days, required):
            StatusCard("Узнаём вашу норму", "Дней в норме \(days), нужно \(required). "
                + "Последние \(PlanText.days(ReadinessParameters.standard.hrvWindow.currentDays)) в норму ещё не входят. "
                + "Надевайте часы на ночь.") {
                DayCounter(days: days, required: required)
                freshness(alignment: .center)
                refreshState
                NavigationLink("Подробности") { ReadinessScreen() }
                    .frame(minHeight: 44)
            }
        case .noZone(let reason):
            StatusCard("Готовность не посчитана", noZoneText(reason)) {
                freshness(alignment: .center)
                retry
                NavigationLink("Подробности") { ReadinessScreen() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        case .failed(let error):
            StatusCard("Готовность не посчитана", "\(error)\nВеса без поправки.") { retry }
        case .unavailable:
            StatusCard("Готовность не посчитана",
                       "«Здоровье» на этом устройстве недоступно. Веса без поправки.") { EmptyView() }
        }
    }

    private var weightText: String? {
        assignment.map { TodayPanel.weightText(multiplier: $0.readinessMultiplier, isLightened: $0.isLightened) }
    }

    private var loadingText: String {
        guard let progress = model.progress else { return "Читаю данные «Здоровья»" }
        return "Прочитано серий: \(progress.done) из \(progress.total)"
    }

    private func noZoneText(_ reason: ReadinessReason) -> String {
        guard reason == .hrvNoData else { return "\(reason.text). Веса по плану." }
        return "\(reason.text). Нет данных или нет доступа: проверьте приложение «Здоровье». Веса по плану."
    }

    @ViewBuilder
    private var retry: some View {
        refreshState
        if !model.isLoading {
            Button("Повторить", action: calculate)
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    /// За какой момент числа и нет ли давно новых замеров.
    @ViewBuilder
    private func freshness(alignment: HorizontalAlignment) -> some View {
        if let outcome = model.outcome {
            let calendar = ReadinessModel.calendarNow()
            VStack(alignment: alignment, spacing: 8) {
                Text(verbatim: ReadinessFreshness.text(startedAt: outcome.startedAt, lastHRV: outcome.lastHRV,
                                                       now: now, calendar: calendar).keepingUnits)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                if let warning = ReadinessFreshness.staleWarning(lastHRV: outcome.lastHRV, now: now, calendar: calendar) {
                    ProblemText(warning)
                }
            }
        }
    }

    /// Обновление прежнего итога: идёт или не удалось.
    @ViewBuilder
    private var refreshState: some View {
        if model.isLoading {
            ReadinessProgressLine(progress: model.progress)
        } else if let error = model.refreshError ?? model.authorizationError, panel != .failed(error) {
            ProblemText(error)
        }
    }
}

// MARK: - Зона

private struct ZoneSummary: View {
    let zone: ReadinessZone
    let result: ReadinessResult
    let weightText: String?
    /// Пометка под словом: оценка предварительная.
    var mark: String?
    /// Окна, по которым посчитан итог: они названы в подписях показателей.
    var parameters = ReadinessParameters.standard
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            stack(spacing: 22) {
                ZoneArcs(zone: zone, icon: icon)
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: zone.dayWord)
                        .font(.title.weight(.semibold))
                        .foregroundStyle(Theme.zone(zone))
                        .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    if let mark {
                        Text(verbatim: mark)
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    Text(verbatim: reason)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            stack(spacing: 14, crossAxis: .top) {
                ForEach(ReadinessMetric.allCases, id: \.self) { metric in
                    Indicator(title: metric.tileTitle(parameters: parameters),
                              value: result.indicatorValue(metric).map(metric.valueText) ?? "нет",
                              zone: result.indicatorZone(metric))
                }
            }
        }
        .contentShape(Rectangle())
    }

    /// В строку, а при очень крупном шрифте в столбик.
    private func stack(spacing: CGFloat, crossAxis: VerticalAlignment = .center,
                       @ViewBuilder content: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: crossAxis, spacing: spacing))
        return layout { content() }
    }

    private var reason: String {
        ((result.mainReasons.map(\.text) + [weightText].compactMap { $0 }).joined(separator: ". ") + ".").keepingUnits
    }

    /// Луна только если зону опустил сон: иначе она подсказывала бы неверную причину.
    private var icon: String {
        if zone == .green { return "checkmark.circle" }
        return result.sleep.lowersZone ? "moon" : "heart.fill"
    }
}

/// Шкала из трёх дуг: текущая зона яркая, остальные бледные. Доли и стрелки нет,
/// потому что расчёт даёт зону, а не число.
private struct ZoneArcs: View {
    let zone: ReadinessZone
    let icon: String

    var body: some View {
        ZStack {
            arc(.red, from: 145, to: 209)
            arc(.yellow, from: 232, to: 308)
            arc(.green, from: 331, to: 395)
            Image(systemName: icon)
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(Theme.zone(zone))
                .position(x: 48, y: 48)
        }
        .frame(width: 96, height: 84)
        // Слово зоны написано рядом.
        .accessibilityHidden(true)
    }

    /// Углы от оси вправо по часовой стрелке, как на экране.
    private func arc(_ item: ReadinessZone, from start: Double, to end: Double) -> some View {
        Path { path in
            path.addArc(center: CGPoint(x: 48, y: 44), radius: 40,
                        startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
        }
        .stroke(Theme.zone(item).opacity(item == zone ? 1 : 0.3), style: StrokeStyle(lineWidth: 6, lineCap: .round))
    }
}

/// Показатель: название, число и черта цвета зоны, которую дал бы он один.
private struct Indicator: View {
    let title: String
    let value: String
    let zone: ReadinessZone?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
            Text(verbatim: value)
                .font(.title3.weight(.semibold).monospacedDigit())
                // При увеличенном шрифте в колонке число чуть сжимается, иначе «уд/мин»
                // рвётся по косой черте. При очень крупном показатели стоят столбиком.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Capsule()
                .fill(zone.map(Theme.zone) ?? Color.white.opacity(0.2))
                .frame(width: 28, height: 3)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension String {
    /// Неразрывный пробел после числа: «25 %» и «8 ч» не расходятся по двум строкам.
    var keepingUnits: String {
        replacingOccurrences(of: "([0-9]) ", with: "$1\u{00A0}", options: .regularExpression)
    }
}

// MARK: - Карточка без зоны

private struct StatusCard<Content: View>: View {
    let title: String
    let text: String
    @ViewBuilder let content: Content

    init(_ title: String, _ text: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.text = text
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 9) {
                Text(verbatim: title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: text.keepingUnits)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .multilineTextAlignment(.center)
            .padding(.bottom, 8)
            content
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.cardPadding)
        .background(
            EllipticalGradient(stops: [.init(color: Theme.accent.opacity(0.17), location: 0),
                                       .init(color: Theme.card, location: 0.7)],
                               center: .top, startRadiusFraction: 0, endRadiusFraction: 1.2),
            in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }
}

/// Ход чтения. Пока общего числа нет, полоса пустая: доля была бы выдумкой.
private struct ProgressBar: View {
    let progress: ReadinessModel.Progress?

    var body: some View {
        let share = progress.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 } ?? 0
        Capsule()
            .fill(Theme.quietFill)
            .overlay(alignment: .leading) {
                GeometryReader { geometry in
                    Capsule().fill(Theme.accent).frame(width: geometry.size.width * min(share, 1))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
    }
}

/// Сколько дней нормы набралось: по делению на день.
private struct DayCounter: View {
    let days: Int
    let required: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(required, 0), id: \.self) { index in
                Capsule().fill(index < days ? Theme.accent : Color.white.opacity(0.12))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
