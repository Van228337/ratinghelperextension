import SwiftUI

public struct SemesterDashboardView: View {
    @EnvironmentObject private var appState: AppState
    @State private var history: [SemesterHistoryItem] = []

    private let embedsNavigationStack: Bool

    public init(embedsNavigationStack: Bool = true) {
        self.embedsNavigationStack = embedsNavigationStack
    }

    private var averageRating: Double {
        guard !history.isEmpty else { return 0.0 }
        let sum = history.reduce(0.0) { $0 + $1.rating }
        return sum / Double(history.count)
    }

    private var averageGrade: AcademicGrade {
        AcademicGrade.from(percentage: averageRating)
    }

    private var debtsCount: Int {
        history.filter { $0.rating < 59.01 }.count
    }

    public var body: some View {
        Group {
            if embedsNavigationStack {
                NavigationStack { dashboard }
            } else {
                dashboard
            }
        }
    }

    private var dashboard: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    summaryCard
                    RatingHistoryView()
                    subjectsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
                // Ширина ровно как у ScrollView: контент физически не может
                // стать шире экрана, поэтому страница не тянется по горизонтали.
                .containerRelativeFrame(.horizontal, alignment: .leading)
                .id("dashboard_top")
            }
            .background(AppTheme.background)
            .onReceive(NotificationCenter.default.publisher(for: .scrollToTopTab)) { notif in
                if let tabIdx = notif.userInfo?["tabIndex"] as? Int, tabIdx == 3 {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo("dashboard_top", anchor: .top)
                    }
                }
            }
        }
        .navigationTitle("Сводка семестра")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            history = await LocalStore.shared.loadSemesterHistory()
        }
    }

    // MARK: - Summary

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Средний балл за семестр")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Text(history.isEmpty ? "—" : String(format: "%.2f%%", averageRating))
                .font(.largeTitle.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)

            summaryStatusBadge

            Divider()

            HStack(spacing: 16) {
                statisticCell(
                    value: "\(history.count)",
                    title: "Дисциплин",
                    tint: .primary
                )

                Divider()
                    .frame(height: 34)

                statisticCell(
                    value: "\(debtsCount)",
                    title: "Задолженностей",
                    tint: debtsCount > 0 ? AppTheme.dangerText : AppTheme.successText
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private var summaryStatusBadge: some View {
        let color: Color = history.isEmpty ? .secondary : averageGrade.color
        let text = history.isEmpty ? "Нет данных" : averageGrade.title

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)

            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.secondary.opacity(0.10), in: Capsule())
        .overlay(
            Capsule().stroke(color.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private func statisticCell(value: String, title: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(tint)

            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Subjects

    @ViewBuilder
    private var subjectsSection: some View {
        if history.isEmpty {
            emptyHistoryView
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center) {
                    Text("Учтённые предметы")
                        .font(.headline)

                    Spacer()

                    Button("Очистить всё") {
                        clearAllHistory()
                    }
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.dangerText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Очистить всю историю предметов")
                }
                .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    ForEach(history) { item in
                        subjectRow(item)

                        if item.id != history.last?.id {
                            Divider()
                                .padding(.leading, 16)
                        }
                    }
                }
                .background(
                    AppTheme.cardBackground,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
            }
        }
    }

    private func subjectRow(_ item: SemesterHistoryItem) -> some View {
        // Цвет с учётом типа контроля: зачёт — зелёный с 59.01 (ниже красный),
        // оценочные предметы — шкала 2/3/4/5. Сначала ищем живой Subject по id,
        // иначе разбираем сохранённый тип.
        let liveType = appState.subjects.first(where: { $0.id == item.subjectId })?.assessmentType
        let storedType = item.assessmentType.flatMap { AssessmentType.parse($0) }
        let resolvedType: AssessmentType? = {
            if let liveType, liveType != .unknown { return liveType }
            if let storedType, storedType != .unknown { return storedType }
            return nil
        }()
        let dotColor = AcademicEvaluation.ratingColor(percentage: item.rating, assessmentType: resolvedType)

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if !item.teacher.isEmpty {
                    Text(item.teacher)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)

                Text(String(format: "%.1f%%", item.rating))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.10), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Рейтинг \(String(format: "%.1f", item.rating)) процентов")

            Button {
                removeItem(item)
            } label: {
                Image(systemName: "trash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Удалить предмет \(item.name)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
    }

    private var emptyHistoryView: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("История семестра пуста")
                .font(.subheadline.weight(.medium))

            Text("Открывайте предметы в журнале, и они появятся здесь для отслеживания рейтинга.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    // MARK: - Actions

    private func removeItem(_ item: SemesterHistoryItem) {
        Task {
            await LocalStore.shared.removeSemesterHistoryItem(id: item.id)
            history.removeAll { $0.id == item.id }
        }
    }

    private func clearAllHistory() {
        Task {
            await LocalStore.shared.clearSemesterHistory()
            history = []
        }
    }
}
