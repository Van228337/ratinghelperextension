import SwiftUI

/// Положение шапки журнала в системе координат прокрутки.
private struct HeaderOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

public struct JournalView: View {
    public let subject: Subject
    /// ВАЖНО: @ObservedObject вместо @EnvironmentObject. На iOS 26.4 при layout-замере
    /// навигационного бара (UIKitBarItemHost.initializeSize) body пушнутого экрана
    /// оценивается с неполным окружением — доступ к @EnvironmentObject падал
    /// EXC_BREAKPOINT ("No ObservableObject of type AppState found"). Явная передача
    /// объекта устраняет сам механизм краша.
    @ObservedObject public var appState: AppState
    @State private var scores: [Double] = []
    @State private var bonusEnabled: Bool = false
    @State private var bonusPoints: Double = 0.0
    @State private var isExam: Bool = false
    @State private var examScore: Double = 60.0
    @State private var selectedTarget: Double = 84.01
    @State private var isPlanSaved: Bool = false
    /// Аудит 4.4: задача отложенного сброса «План сохранён» (отменяемая).
    @State private var planSavedResetTask: Task<Void, Never>?
    @State private var showsInlineTitle: Bool = false
    @State private var hasSeenHeader: Bool = false

    private static let scrollSpace = "journal_scroll"

    // Sheets
    @State private var showingReviewsSheet: Bool = false
    @State private var selectedCheckpointForMaterials: CheckpointItem? = nil
    @State private var showingAddTaskSheet: Bool = false
    @State private var selectedCheckpointForTask: CheckpointItem? = nil

    private var journal: JournalData? {
        appState.currentJournal
    }

    private var allGradedEntries: [CheckpointItem] {
        guard let j = journal else { return [] }
        return j.allContinuousAssignments
    }

    // Аудит 4.1: мемоизация расчётов движка рейтинга. Три вычисляемых свойства вызываются
    // несколько раз за один проход body (и на каждый кадр жеста слайдера), каждый раз запуская
    // RatingCalculator/TargetCalculator/RangeForecaster заново; rangeForecast внутри снова
    // вызывает ratingResult — итог 4 прохода по чек-поинтам на кадр.
    // Решение: единая структура результата, расчёт один раз в начале body (без записи @State
    // во время вычисления body — это UB в SwiftUI), передача результата в подвиды.
    private struct ComputedResults {
        var rating: RatingResult
        var target: TargetGoalResult
        var forecast: RangeForecastResult

        static func compute(
            journal: JournalData?,
            entries: [CheckpointItem],
            scores: [Double],
            bonusContribution: Double,
            isExam: Bool,
            examScore: Double,
            assessmentType: AssessmentType,
            target: Double
        ) -> ComputedResults {
            let rating: RatingResult
            if let j = journal {
                _ = j
                rating = RatingCalculator.compute(
                    entries: entries,
                    scores: scores,
                    bonus: bonusContribution,
                    isExam: isExam,
                    examScore: examScore,
                    assessmentType: assessmentType
                )
            } else {
                let eval = AcademicEvaluation.evaluate(percentage: 0, assessmentType: assessmentType)
                rating = RatingResult(currentControlRating: 0, finalRating: 0, grade: .unsatisfactory, evaluation: eval, subtext: "", totalWeight: 0)
            }
            let targetResult = journal.map { _ in
                TargetCalculator.computeGoal(
                    target: target,
                    entries: entries,
                    currentScores: scores,
                    bonus: bonusContribution,
                    isExam: isExam
                )
            } ?? .allCompleted
            let forecast = journal.map { _ in
                RangeForecaster.computeForecast(
                    entries: entries,
                    currentRating: rating.finalRating,
                    bonus: bonusContribution
                )
            } ?? RangeForecastResult(minRating: 0, currentRating: 0, maxRating: 0)
            return ComputedResults(rating: rating, target: targetResult, forecast: forecast)
        }
    }

    /// Вклад бонусов (единая формула для всех трёх расчётов — без изменения логики).
    private var bonusContribution: Double {
        guard let j = journal else { return 0.0 }
        return bonusEnabled ? (
            j.bonusInfo.known ? (bonusPoints * j.bonusInfo.percentPerPoint) : bonusPoints
        ) : 0.0
    }

    public var body: some View {
        // Аудит 4.1: единый расчёт движка на один проход body вместо 4 проходов на кадр жеста.
        let computed = ComputedResults.compute(
            journal: journal,
            entries: allGradedEntries,
            scores: scores,
            bonusContribution: bonusContribution,
            isExam: isExam,
            examScore: examScore,
            assessmentType: subject.assessmentType,
            target: selectedTarget
        )
        return ScrollView {
            VStack(spacing: 12) {
                // Header card
                headerCard
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: HeaderOffsetKey.self,
                                value: geo.frame(in: .named(Self.scrollSpace)).maxY
                            )
                        }
                    )

                if appState.isLoading && journal == nil {
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.2)
                        Text("Загрузка журнала оценок...")
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 40)
                } else if journal == nil, let loadError = appState.errorMessage, !appState.isOfflineMode {
                    // Сетевой сбой без сохранённой копии: показываем ошибку и повтор,
                    // а не пустой экран под шапкой (antislop R-27).
                    errorState(loadError)
                } else if let j = journal {
                    // Checkpoint change notifications banner
                    if !appState.activeCheckpointNotices.isEmpty {
                        checkpointNoticesBanner
                    }

                    // Draft active banner
                    if appState.activeDraft != nil {
                        draftBanner
                    }

                    // Offline mode banner
                    if appState.isOfflineMode {
                        HStack(spacing: 6) {
                            Image(systemName: "wifi.slash")
                                .font(.caption2)
                            Text("Офлайн-режим: показаны сохранённые баллы")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundColor(AppTheme.warningOrange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(AppTheme.warningOrange.opacity(0.12))
                        .cornerRadius(8)
                    }

                    // Main Rating Grade Card
                    gradeCard(computed.rating)

                    // Range Forecast
                    if appState.settings.rangeForecast {
                        RangeForecastView(forecast: computed.forecast, assessmentType: subject.assessmentType)
                            .journalBlock()
                    }

                    // Target Goal Calculator
                    if appState.settings.targetCalc {
                        TargetGoalView(
                            result: computed.target,
                            selectedTarget: selectedTarget,
                            assessmentType: subject.assessmentType,
                            onSelectTarget: { selectedTarget = $0 },
                            onApplyScores: { applied in
                                scores = applied
                            },
                            onApplyExam: { examScore = $0 }
                        )
                        .journalBlock()
                    }

                    // Quick Actions
                    if appState.settings.quickActions {
                        SimulatorControlBar(
                            onRemainingMax: {
                                for i in 0..<allGradedEntries.count {
                                    if allGradedEntries[i].current == 0 || (i < scores.count && scores[i] == 0) {
                                        if i < scores.count {
                                            scores[i] = allGradedEntries[i].max
                                        }
                                    }
                                }
                            },
                            onAllMax: {
                                for i in 0..<allGradedEntries.count {
                                    if i < scores.count {
                                        scores[i] = allGradedEntries[i].max
                                    }
                                }
                            },
                            onReset: {
                                resetToFact()
                            }
                        )
                        .journalBlock()
                    }

                    // Моделирование: сохранение плана и бонусы — один блок
                    modelingBlock

                    // Учёт экзамена — отдельный блок
                    if appState.settings.examMode {
                        examBlock
                    }

                    // 1. Current Control Checkpoints Section
                    if !j.currentControl.isEmpty {
                        checkpointsSection(
                            title: "Текущий контроль",
                            icon: "pencil.and.list.clipboard",
                            items: j.currentControl,
                            globalStartIndex: 0
                        )
                    }

                    // 2. Laboratory Works Section
                    if !j.labs.isEmpty {
                        checkpointsSection(
                            title: "Лабораторные работы",
                            icon: "flask.fill",
                            items: j.labs,
                            globalStartIndex: j.currentControl.count
                        )
                    }

                    // 3. Course Works / Projects Section
                    if !j.courseWorksOrProjects.isEmpty {
                        checkpointsSection(
                            title: "Курсовая работа",
                            icon: "doc.text.fill",
                            items: j.courseWorksOrProjects,
                            globalStartIndex: j.currentControl.count + j.labs.count
                        )
                    }

                    // 4. Other sections (Bonuses, Attestation)
                    if !j.bonuses.isEmpty {
                        readOnlySection(title: "Официальные бонусы", icon: "star.fill", items: j.bonuses)
                    }
                    if !j.attestation.isEmpty {
                        readOnlySection(title: "Промежуточная аттестация", icon: "graduationcap.fill", items: j.attestation)
                    }
                }
            }
            .padding(.top, 8)
        }
        .coordinateSpace(name: Self.scrollSpace)
        .onPreferenceChange(HeaderOffsetKey.self) { maxY in
            handleHeaderOffset(maxY)
        }
        .background(AppTheme.background.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsInlineTitle {
                ToolbarItem(placement: .principal) {
                    Text(subject.disciplineName)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityAddTraits(.isHeader)
                }
            }

            if !showsInlineTitle {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // Кнопка быстрого добавления задачи по этому предмету
                    Button {
                        selectedCheckpointForTask = nil
                        showingAddTaskSheet = true
                    } label: {
                        Image(systemName: "plus.rectangle.on.rectangle")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .help("В план")
                    .accessibilityLabel("В план")

                    // Кнопка перехода к отзывам о преподавателе
                    if !subject.instructor.isEmpty && appState.settings.teacherReviews {
                        Button {
                            showingReviewsSheet = true
                        } label: {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .help("Отзывы")
                        .accessibilityLabel("Отзывы")
                    }
                }
            }
        }
        .task { [weak appState] in
            // Аудит 3.2 / п.2.6 ТЗ: единая синхронизация баллов на событие «контент готов»
            // (показан кэш ИЛИ завершена сетевая загрузка) вместо дублирования вызовов.
            // Колбэк самозащищающийся: живёт, только пока активна дисциплина этого экрана.
            guard let appState else { return }
            appState.onContentReady = { [weak appState] in
                guard let appState, appState.activeSubject?.id == subject.id else { return }
                syncInitialScores()
            }
            await appState.loadJournal(for: subject)
        }
        .onChange(of: allGradedEntries.count) { _, _ in
            // SWR: сетевая фаза могла заменить журнал другим числом работ после первичной
            // синхронизации (кэш-фазой). Без этого scores рассинхронизируется по длине —
            // в моделировании цели запись suggested[idx] давала "Index out of range".
            // syncInitialScores сам применит черновик, если тот совпадает по длине.
            syncInitialScores()
        }
        .onDisappear {
            // Отменяем таймер сброса «План сохранён»; колбэк onContentReady не снимаем:
            // он защищён проверкой activeSubject и перезаписывается следующим экраном журнала.
            planSavedResetTask?.cancel()
        }
        .sheet(isPresented: $showingReviewsSheet) {
            TeacherReviewsView(teacherName: subject.instructor, subjectName: subject.disciplineName, subjectId: subject.disciplineId)
                .environmentObject(appState)
        }
        .sheet(item: $selectedCheckpointForMaterials) { checkpoint in
            MaterialsView(checkpoint: checkpoint, subjectId: subject.disciplineId, teacherName: subject.instructor)
        }
        .sheet(isPresented: $showingAddTaskSheet) {
            CreateTaskSheet(prefilledSubject: subject, prefilledCheckpoint: selectedCheckpointForTask)
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44))
                .foregroundColor(AppTheme.dangerRed)
            Text("Не удалось загрузить журнал")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task {
                    await appState.loadJournal(for: subject)
                }
            } label: {
                Label("Повторить", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.susuBluePrimary)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    /// Первое измерение при открытии экрана может прийти до раскладки шапки
    /// (maxY ≈ 0). Пока шапка ни разу не была видна целиком, состояние не меняем.
    private func handleHeaderOffset(_ maxY: CGFloat) {
        if maxY > 40 {
            hasSeenHeader = true
            updateInlineTitle(scrolledPast: false)
            return
        }
        guard hasSeenHeader else { return }
        updateInlineTitle(scrolledPast: maxY < 20)
    }

    private func updateInlineTitle(scrolledPast: Bool) {
        guard scrolledPast != showsInlineTitle else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            showsInlineTitle = scrolledPast
        }
    }

    private func syncInitialScores() {
        guard let j = appState.currentJournal else { return }
        let totalCount = allGradedEntries.count

        // If there is an active draft plan, restore it
        if let draft = appState.activeDraft, draft.scores.count == totalCount {
            self.scores = draft.scores
            self.bonusPoints = draft.bonus
            self.bonusEnabled = draft.bonus > 0
            self.isExam = draft.isExam
            self.examScore = draft.examScore
        } else {
            self.scores = allGradedEntries.map { $0.current }
            if j.bonusInfo.detectedPoints > 0 {
                self.bonusPoints = j.bonusInfo.detectedPoints
                self.bonusEnabled = true
            }
        }
    }

    private func resetToFact() {
        guard journal != nil else { return }
        scores = allGradedEntries.map { $0.current }
        isExam = false
        examScore = 60.0
        bonusEnabled = false
        bonusPoints = 0.0
        Task {
            await appState.revertPlan()
        }
    }

    /// Сохранение смоделированного плана. Доступно при включённой настройке
    /// «Сохранение планов моделирования», независимо от быстрых действий.
    private func savePlan() {
        guard journal != nil else { return }
        Task {
            await appState.savePlan(
                scores: scores,
                bonus: bonusPoints,
                isExam: isExam,
                examScore: examScore
            )
            isPlanSaved = true
            // Аудит 4.4: отменяемая задержка вместо DispatchQueue.main.asyncAfter —
            // повторное сохранение отменяет предыдущий таймер, уход с экрана тоже.
            planSavedResetTask?.cancel()
            planSavedResetTask = Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                isPlanSaved = false
            }
        }
    }

    // MARK: - Subviews
    private var savePlanButton: some View {
        Button {
            savePlan()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isPlanSaved ? "checkmark.circle.fill" : "square.and.arrow.down")
                    .font(.subheadline.weight(.semibold))
                Text(isPlanSaved ? "План сохранён" : "Сохранить план моделирования")
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(isPlanSaved ? AppTheme.successGreen : AppTheme.susuBluePrimary)
    }

    private var checkpointNoticesBanner: some View {
        VStack(spacing: 8) {
            ForEach(appState.activeCheckpointNotices) { notice in
                checkpointNoticeRow(notice)
            }
        }
        .padding(.horizontal)
    }

    private func checkpointNoticeRow(_ notice: CheckpointChangeNotice) -> some View {
        let isWeight = notice.isWeightChange
        let themeColor: Color = isWeight ? AppTheme.warningOrange : AppTheme.dangerRed

        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: isWeight ? "scalemass.fill" : "arrow.down.circle.fill")
                .foregroundColor(themeColor)
                .font(.title3)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(isWeight ? "Изменение параметров точки" : "Снижение балла")
                    .font(.caption.weight(.bold))
                    .foregroundColor(themeColor)

                Text(notice.message)
                    .font(.footnote)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(formatNoticeDate(notice.detectedAt))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button {
                Task {
                    await appState.dismissCheckpointNotice(id: notice.id)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.secondary.opacity(0.7))
                    .font(.body)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(themeColor.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(themeColor.opacity(0.35), lineWidth: 1)
        )
    }

    // Аудит 3.3: переиспользуемый форматтер дат уведомлений об изменении контрольных точек.
    private static let noticeDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM в HH:mm"
        return f
    }()

    private func formatNoticeDate(_ date: Date) -> String {
        Self.noticeDateFormatter.string(from: date)
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(subject.disciplineName)
                .font(.title2.weight(.bold))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                AssessmentBadgeView(type: subject.assessmentType)

                if !subject.instructor.isEmpty {
                    Text("·")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Label(subject.instructor, systemImage: "person.crop.circle")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    private var draftBanner: some View {
        HStack {
            Image(systemName: "pencil.circle.fill")
                .foregroundColor(AppTheme.warningOrange)
            Text("Применён сохранённый план моделирования")
                .font(.caption.weight(.medium))
                .foregroundColor(AppTheme.warningOrange)
            Spacer()
            Button("Сброс") {
                resetToFact()
            }
            .font(.caption.weight(.bold))
            .foregroundColor(AppTheme.warningOrange)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AppTheme.warningOrange.opacity(0.12))
        .cornerRadius(12)
        .padding(.horizontal)
    }

    private func gradeCard(_ rating: RatingResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Рейтинг БРС")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                HStack(alignment: .center, spacing: 12) {
                    Text(String(format: "%.2f%%", rating.finalRating))
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundColor(rating.evaluation.color)

                    Spacer(minLength: 0)

                    GradeBadgeView(grade: rating.grade, evaluation: rating.evaluation)
                }
            }

            Text(rating.subtext)
                .font(.subheadline)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .journalBlock()
    }

    /// «Сохранить план моделирования» и «Учитывать бонусы» — один блок.
    private var modelingBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if appState.settings.saveDrafts {
                savePlanButton
                Divider()
            }
            bonusCard
        }
        .journalBlock()
    }

    private var examBlock: some View {
        examCard
            .journalBlock()
    }

    private var examCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $isExam) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Учёт сдачи экзамена / дифзачёта")
                        .font(.subheadline.weight(.semibold))
                    Text("Формула: 60% текущий контроль + 40% экзамен")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            if isExam {
                HStack(spacing: 14) {
                    Text("Балл:")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)

                    Slider(value: $examScore, in: 0...100, step: 1)
                        .tint(AppTheme.susuBluePrimary)

                    Text("\(Int(examScore))%")
                        .font(.headline.weight(.bold))
                        .frame(width: 48, alignment: .trailing)
                }
                .padding(.top, 4)
            }
        }
    }

    private var bonusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $bonusEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Учитывать бонусы")
                        .font(.subheadline.weight(.semibold))
                    if let j = journal, j.bonusInfo.known {
                        Text("Коэффициент: 1 бонусный балл = +\(String(format: "%.2f", j.bonusInfo.percentPerPoint))%")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    } else {
                        Text("1 балл = +1.0% к итоговому рейтингу")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }

            if bonusEnabled {
                HStack {
                    Text("Бонусные баллы:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Stepper(value: $bonusPoints, in: 0...50, step: 0.5) {
                        Text(String(format: "%.1f б.", bonusPoints))
                            .font(.subheadline.weight(.bold))
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func checkpointsSection(title: String, icon: String, items: [CheckpointItem], globalStartIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(AppTheme.susuBluePrimary)
                Text(title)
                    .font(.headline)
                Spacer()
                Text("Работ: \(items.count)")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(0..<items.count, id: \.self) { idx in
                    let entry = items[idx]
                    let globalIdx = globalStartIndex + idx
                    let current = globalIdx < scores.count ? scores[globalIdx] : entry.current

                    let notice = appState.activeCheckpointNotices.first(where: { $0.checkpointTitle == entry.title })

                    CheckpointRowView(
                        entry: entry,
                        currentScore: current,
                        onScoreChange: { newScore in
                            if globalIdx < scores.count {
                                scores[globalIdx] = newScore
                            }
                        },
                        onOpenMaterials: {
                            selectedCheckpointForMaterials = entry
                        },
                        onAddTask: {
                            selectedCheckpointForTask = entry
                            showingAddTaskSheet = true
                        },
                        communityMaterialsEnabled: appState.settings.communityMaterials,
                        notice: notice
                    )
                    .padding(.vertical, 4)

                    if idx < items.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .journalBlock()
    }

    private func readOnlySection(title: String, icon: String, items: [CheckpointItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(.secondary)
                Text(title)
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 8) {
                ForEach(items) { item in
                    HStack {
                        Text(item.title)
                            .font(.subheadline)
                        Spacer()
                        Text("\(String(format: "%g", item.current)) / \(String(format: "%g", item.max))")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
        .journalBlock()
    }
}
