import SwiftUI
import Charts

public struct RatingHistoryView: View {
    @EnvironmentObject private var appState: AppState
    @State private var points: [RatingHistoryPoint] = []
    @State private var period: Period = .month
    @State private var selectedSubjectId: String? = nil
    @State private var selectedDate: Date?
    @State private var manuallySelectedPointId: String? = nil

    public enum Period: String, CaseIterable, Identifiable {
        case month = "Месяц"
        case quarter = "3 месяца"
        case all = "Всё время"
        public var id: String { rawValue }
        var days: Int? { self == .month ? 30 : (self == .quarter ? 90 : nil) }
    }

    private var availableSubjects: [Subject] {
        appState.subjects.filter { !$0.isHidden && $0.termNumber == appState.selectedTerm }
    }

    private var selectedSubjectTitle: String {
        if let id = selectedSubjectId, let sub = availableSubjects.first(where: { $0.id == id }) {
            return sub.displayName
        }
        return "Общий рейтинг"
    }

    private var visiblePoints: [RatingHistoryPoint] {
        guard let days = period.days else { return points }
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        return points.filter { date(for: $0) >= cutoff }
    }

    private var yDomain: ClosedRange<Double> {
        let ratings = visiblePoints.map(\.rating)
        guard !ratings.isEmpty else { return 0...100 }
        let minR = ratings.min() ?? 0.0
        let maxR = ratings.max() ?? 100.0

        // Разумные отступы вокруг минимума и максимума с кратностью 5%.
        var lower = max(0.0, floor((minR - 6.0) / 5.0) * 5.0)
        var upper = min(100.0, ceil((maxR + 6.0) / 5.0) * 5.0)

        // Минимальный видимый диапазон шкалы — 20 баллов, чтобы график не скакал.
        if (upper - lower) < 20.0 {
            lower = max(0.0, lower - 8.0)
            upper = min(100.0, max(lower + 22.0, upper + 5.0))
        }
        return lower...upper
    }

    /// Небольшой отступ по датам, чтобы маркеры у краёв не обрезались.
    private var xDomain: ClosedRange<Date> {
        guard let first = visiblePoints.first.map({ date(for: $0) }),
              let last = visiblePoints.last.map({ date(for: $0) }) else {
            let now = Date()
            return now.addingTimeInterval(-3600)...now.addingTimeInterval(3600)
        }
        let span = last.timeIntervalSince(first)
        let pad = max(span * 0.03, 3600)
        return first.addingTimeInterval(-pad)...last.addingTimeInterval(pad)
    }

    private var activeSelectedPoint: RatingHistoryPoint? {
        if let manId = manuallySelectedPointId, let p = visiblePoints.first(where: { $0.id == manId }) {
            return p
        }
        guard let selDate = selectedDate, !visiblePoints.isEmpty else { return nil }
        return visiblePoints.min(by: {
            abs(date(for: $0).timeIntervalSince(selDate)) < abs(date(for: $1).timeIntervalSince(selDate))
        })
    }

    private var lastVisiblePoint: RatingHistoryPoint? {
        visiblePoints.last
    }

    private var currentPoint: RatingHistoryPoint? {
        activeSelectedPoint ?? lastVisiblePoint
    }

    private var deltaFromPrevious: Double? {
        guard visiblePoints.count >= 2 else { return nil }
        let last = visiblePoints[visiblePoints.count - 1].rating
        let prev = visiblePoints[visiblePoints.count - 2].rating
        return last - prev
    }

    private var currentDelta: Double? {
        if let selected = activeSelectedPoint {
            return delta(for: selected)
        }
        return deltaFromPrevious
    }

    private func delta(for point: RatingHistoryPoint) -> Double? {
        guard let idx = visiblePoints.firstIndex(where: { $0.id == point.id }), idx > 0 else { return nil }
        return point.rating - visiblePoints[idx - 1].rating
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            controlsRow

            if visiblePoints.isEmpty {
                emptyChartState
            } else {
                chart
                statsBlock
                historyStrip
            }
        }
        .padding(16)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .task(id: appState.selectedTerm) { await load() }
    }

    // MARK: - Header / controls

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Динамика рейтинга")
                .font(.headline)

            Spacer(minLength: 8)

            periodMenu
        }
    }

    @ViewBuilder
    private var controlsRow: some View {
        if !availableSubjects.isEmpty {
            HStack(spacing: 8) {
                subjectMenu
                Spacer(minLength: 0)
            }
        }
    }

    private var subjectMenu: some View {
        Menu {
            Button {
                selectSubject(nil)
            } label: {
                if selectedSubjectId == nil {
                    Label("Общий рейтинг", systemImage: "checkmark")
                } else {
                    Text("Общий рейтинг")
                }
            }

            Divider()

            ForEach(availableSubjects) { sub in
                Button {
                    selectSubject(sub.id)
                } label: {
                    if selectedSubjectId == sub.id {
                        Label(sub.displayName, systemImage: "checkmark")
                    } else {
                        Text(sub.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selectedSubjectId == nil ? "chart.line.uptrend.xyaxis" : "book.closed.fill")
                    .font(.caption.weight(.semibold))

                Text(selectedSubjectTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(AppTheme.susuBluePrimary)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Показатель графика: \(selectedSubjectTitle)")
    }

    private var periodMenu: some View {
        Menu {
            ForEach(Period.allCases) { p in
                Button {
                    period = p
                    manuallySelectedPointId = nil
                    selectedDate = nil
                } label: {
                    if period == p {
                        Label(p.rawValue, systemImage: "checkmark")
                    } else {
                        Text(p.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(period.rawValue)
                    .font(.subheadline.weight(.medium))

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(AppTheme.susuBluePrimary)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Период: \(period.rawValue)")
    }

    // MARK: - Chart

    private var chart: some View {
        Chart {
            ForEach(visiblePoints) { point in
                // Ступенчатая линия: замер дискретен и действует до следующего замера,
                // поэтому честная форма — горизонтальный отрезок + вертикальный скачок
                // в момент нового значения. Линейная интерполяция рисовала ложную
                // «постепенную» диагональ между редкими замерами (16.7 → 83.3 за месяц).
                if let next = nextPoint(after: point) {
                    LineMark(
                        x: .value("Дата", date(for: point)),
                        y: .value("Рейтинг", point.rating)
                    )
                    .foregroundStyle(AppTheme.susuBluePrimary)
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    LineMark(
                        x: .value("Следующий замер", date(for: next)),
                        y: .value("Рейтинг", point.rating)
                    )
                    .foregroundStyle(AppTheme.susuBluePrimary)
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                } else {
                    // Последняя точка: короткий хвост вправо — «значение действует до сих пор».
                    LineMark(
                        x: .value("Дата", date(for: point)),
                        y: .value("Рейтинг", point.rating)
                    )
                    .foregroundStyle(AppTheme.susuBluePrimary)
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                    LineMark(
                        x: .value("Действует до", xDomain.upperBound),
                        y: .value("Рейтинг", point.rating)
                    )
                    .foregroundStyle(AppTheme.susuBluePrimary)
                    .interpolationMethod(.linear)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                AreaMark(
                    x: .value("Дата", date(for: point)),
                    yStart: .value("Минимум", yDomain.lowerBound),
                    yEnd: .value("Рейтинг", point.rating)
                )
                .foregroundStyle(AppTheme.susuBluePrimary.opacity(0.07))
                .interpolationMethod(.linear)

                PointMark(
                    x: .value("Дата", date(for: point)),
                    y: .value("Рейтинг", point.rating)
                )
                .foregroundStyle(AppTheme.susuBluePrimary)
                .symbolSize(lastVisiblePoint?.id == point.id ? 44 : 16)
            }

            if let selected = activeSelectedPoint {
                RuleMark(x: .value("Выбрано", date(for: selected)))
                    .foregroundStyle(Color.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                PointMark(
                    x: .value("Выбрано", date(for: selected)),
                    y: .value("Рейтинг", selected.rating)
                )
                .foregroundStyle(AppTheme.susuBluePrimary)
                .symbolSize(80)
            }
        }
        .chartXScale(domain: xDomain)
        .chartYScale(domain: yDomain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                    .foregroundStyle(Color.secondary.opacity(0.12))
                AxisValueLabel {
                    if let d = value.as(Double.self) {
                        Text("\(Int(d))%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                    .foregroundStyle(Color.secondary.opacity(0.08))
                AxisValueLabel(format: .dateTime.day().month(.abbreviated), centered: true)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartPlotStyle { plotContent in
            plotContent.clipped()
        }
        // График занимает ровно предложенную ширину: иначе подписи осей
        // растягивают карточку шире экрана и ScrollView сводки едет по горизонтали.
        .frame(maxWidth: .infinity)
        .frame(height: 180)
    }

    // MARK: - Summary under chart

    private var statsBlock: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(activeSelectedPoint == nil ? "Последний результат" : "Выбранный замер")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if activeSelectedPoint != nil {
                        Button {
                            manuallySelectedPointId = nil
                            selectedDate = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Сбросить выбор точки")
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(currentPoint.map { String(format: "%.2f%%", $0.rating) } ?? "—")
                        .font(.title3.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    if let currentDelta {
                        deltaLabel(currentDelta)
                    }
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text("Замеров: \(visiblePoints.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let currentPoint {
                    Text(formatStatDate(date(for: currentPoint)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func deltaLabel(_ delta: Double) -> some View {
        let isZero = abs(delta) < 0.005
        let color: Color = isZero ? .secondary : (delta > 0 ? AppTheme.successText : AppTheme.dangerText)
        let icon = isZero ? "minus" : (delta > 0 ? "arrow.up.right" : "arrow.down.right")
        let text = isZero
            ? "0.00%"
            : String(format: "%@%.2f%%", delta > 0 ? "+" : "−", abs(delta))

        return HStack(spacing: 2) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))

            Text(text)
                .font(.caption2.weight(.medium))
                .monospacedDigit()
        }
        .foregroundStyle(color)
        .accessibilityLabel(
            isZero
                ? "Без изменений"
                : (delta > 0
                    ? "Рост \(String(format: "%.2f", abs(delta))) процента"
                    : "Снижение \(String(format: "%.2f", abs(delta))) процента")
        )
    }

    // MARK: - History strip

    private var historyStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(visiblePoints.reversed())) { point in
                    let isSelected = activeSelectedPoint?.id == point.id

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            manuallySelectedPointId = point.id
                        }
                    } label: {
                        VStack(spacing: 1) {
                            Text(String(format: "%.1f%%", point.rating))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? AppTheme.susuBluePrimary : .primary)

                            Text(formatShortDate(date(for: point)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? AppTheme.susuBluePrimary.opacity(0.12) : Color.clear,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    isSelected
                                        ? AppTheme.susuBluePrimary.opacity(0.5)
                                        : Color.secondary.opacity(0.25),
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(String(format: "%.1f", point.rating)) процентов, \(formatFullDate(date(for: point)))"
                    )
                }
            }
            .padding(.vertical, 1)
        }
        // Когда лента помещается в экран, она не должна резинить по горизонтали.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private var emptyChartState: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.xyaxis.line")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("История пока не накоплена")
                .font(.subheadline.weight(.medium))

            Text("Точки рейтинга фиксируются автоматически при открытии журнала оценок.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
    }

    // MARK: - Data / formatting

    // Аудит 3.3: переиспользуемые форматтеры/парсер (создавались на каждую точку графика).
    // Форматы и локаль прежние.
    private static let iso8601Parser: ISO8601DateFormatter = ISO8601DateFormatter()

    private static let fullDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy, HH:mm"
        return f
    }()

    private static let statDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f
    }()

    private func selectSubject(_ id: String?) {
        selectedSubjectId = id
        manuallySelectedPointId = nil
        selectedDate = nil
        Task { await load() }
    }

    private func date(for point: RatingHistoryPoint) -> Date {
        Self.iso8601Parser.date(from: point.recordedAt) ?? .distantPast
    }

    /// Следующий по времени замер после указанной точки (для рисования ступеньки).
    private func nextPoint(after point: RatingHistoryPoint) -> RatingHistoryPoint? {
        let t = date(for: point)
        return visiblePoints.first(where: { date(for: $0) > t })
    }

    private func formatFullDate(_ d: Date) -> String {
        Self.fullDateFormatter.string(from: d)
    }

    private func formatStatDate(_ d: Date) -> String {
        Self.statDateFormatter.string(from: d)
    }

    private func formatShortDate(_ d: Date) -> String {
        Self.shortDateFormatter.string(from: d)
    }

    private func load() async {
        let userId = appState.effectiveUserId
        guard !userId.isEmpty else { return }
        points = await SupabaseService.shared.loadRatingHistory(
            userId: userId,
            term: appState.selectedTerm,
            subjectId: selectedSubjectId
        )
    }
}
