import SwiftUI
import Combine

@MainActor
public final class AppState: ObservableObject {
    @Published public var session: UserSession?
    @Published public var isLoggedIn: Bool = false
    @Published public var selectedTerm: Int = 4
    @Published public var selectedArchiveTab: String = "active"
    @Published public var themeMode: AppThemeMode = .system
    @Published public var subjects: [Subject] = []
    @Published public var activeSubject: Subject?
    @Published public var currentJournal: JournalData?
    @Published public var settings: AppSettings = AppSettings()
    @Published public var appUser: SupabaseAppUser?
    @Published public var isLoading: Bool = false
    @Published public var isOfflineMode: Bool = false
    @Published public var lastSyncDescription: String? = nil
    @Published public var errorMessage: String?
    @Published public var activeDraft: SavedPlan?
    @Published public var activeCheckpointNotices: [CheckpointChangeNotice] = []
    /// Уведомление о результате опционального входа в Moodle: показывается
    /// только если основной вход выполнен, а Moodle-подключение не удалось.
    @Published public var moodleNotice: String?

    private let auth = SusuAuthService.shared
    private let journalService = SusuJournalService.shared
    private let supabase = SupabaseService.shared
    private let store = LocalStore.shared

    public var effectiveUserId: String {
        if let u = appUser, !u.userId.isEmpty {
            return u.userId
        }
        if let saved = KeychainHelper.shared.readString(key: "rating_helper_user_uuid"), !saved.isEmpty {
            return saved
        }
        return session?.externalUserId ?? session?.username ?? ""
    }

    public var canUploadFiles: Bool {
        appUser?.canUploadFiles ?? true
    }

    public var canViewMaterials: Bool {
        appUser?.canViewMaterials ?? true
    }

    public var canPublishReviews: Bool {
        appUser?.canPublishReviews ?? true
    }

    public var reviewEditCooldownSeconds: Int {
        appUser?.reviewEditCooldownSeconds ?? 60
    }

    public init() {
        let savedTerm = UserDefaults.standard.integer(forKey: "selected_term_id")
        if savedTerm >= 1 && savedTerm <= 12 {
            self.selectedTerm = savedTerm
        }
        if let savedTab = UserDefaults.standard.string(forKey: "selected_archive_tab"), !savedTab.isEmpty {
            self.selectedArchiveTab = savedTab
        }
        if let savedTheme = UserDefaults.standard.string(forKey: "selected_theme_mode"),
           let mode = AppThemeMode(rawValue: savedTheme) {
            self.themeMode = mode
        }

        Task {
            await initialize()
        }
    }

    public func initialize() async {
        self.settings = await store.loadSettings()
        if let restored = await auth.restoreSavedSession() {
            self.session = restored
            self.isLoggedIn = true
            await loadUserProfile()
            await loadSubjects()
        }
    }

    public func setThemeMode(_ mode: AppThemeMode) {
        self.themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "selected_theme_mode")
    }

    public func setArchiveTab(_ tab: String) {
        self.selectedArchiveTab = tab
        UserDefaults.standard.set(tab, forKey: "selected_archive_tab")
    }

    public func loadUserProfile() async {
        guard let s = session else { return }
        let extUserId = s.externalUserId ?? s.username
        let profile = s.studentProfile

        // Минимизация ПД: передаем исключительно технические ID и группу ЮУрГУ
        let resolved = await supabase.resolveOrRegisterUser(
            externalUserId: extUserId,
            externalIdentity: s.identity,
            username: s.username,
            groupId: profile?.groupId,
            groupName: profile?.groupName,
            appVersion: AppVersion.current,
            deviceInfo: "iPhone / iOS Native"
        )

        self.appUser = resolved
        _ = KeychainHelper.shared.saveString(key: "rating_helper_user_uuid", value: resolved.userId)
    }

    /// Фиксирует принятие правовых документов действующей редакции при входе.
    /// Не блокирует вход: отсутствие миграции в базе или сети просто игнорируется.
    private func recordConsentIfNeeded() async {
        let userId = effectiveUserId
        guard !userId.isEmpty else { return }
        if appUser?.isConsentRevoked == true { return }
        await supabase.recordUserConsent(userId: userId, version: LegalDocuments.currentVersion)
    }

    public func login(loginText: String, passwordText: String, rememberMe: Bool, alsoLoginMoodle: Bool = false) async -> Bool {
        isLoading = true
        errorMessage = nil
        do {
            let newSession = try await auth.login(login: loginText, password: passwordText, rememberMe: rememberMe)
            self.session = newSession
            self.isLoggedIn = true
            await loadUserProfile()
            await recordConsentIfNeeded()
            await loadSubjects()

            // Опциональная дополнительная авторизация в Moodle. Запускается
            // строго после успешного основного входа и не влияет на него:
            // фоновая задача не трогает сессию Rating Helper, а её ошибка
            // лишь показывает отдельное уведомление (см. performMoodleLogin).
            if alsoLoginMoodle {
                let login = loginText
                let password = passwordText
                Task { [weak self] in
                    await self?.performMoodleLogin(username: login, password: password)
                }
            }

            isLoading = false
            return true
        } catch {
            isLoading = false
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Дополнительная попытка входа в Moodle (edu.susu.ru) теми же учётными
    /// данными. Никогда не бросает ошибку наружу и не меняет основную сессию:
    /// неудача только показывает понятное уведомление через moodleNotice.
    private func performMoodleLogin(username: String, password: String) async {
        do {
            _ = try await MoodleAuthService.shared.login(username: username, password: password)
            // Успех: состояние подключения доступно через MoodleAuthService
            // (токен в Keychain). Отдельное уведомление не требуется.
        } catch {
            // Пользователь мог выйти из приложения, пока шёл запрос: тогда
            // токен уже удалён и уведомление не нужно.
            guard isLoggedIn else { return }
            moodleNotice = "Основной вход выполнен, но войти в Moodle не удалось: \(error.localizedDescription)"
        }
    }

    public func logout() async {
        await auth.logout()
        // Moodle-подключение привязано к той же учётной записи: после выхода
        // токен удаляется, чтобы на устройстве не оставался доступ к академическим данным.
        await MoodleAuthService.shared.clearConnection()
        self.session = nil
        self.isLoggedIn = false
        self.moodleNotice = nil
        self.subjects = []
        self.currentJournal = nil
        self.activeSubject = nil
        self.appUser = nil
    }

    public func loadSubjects(forceRefresh: Bool = false) async {
        isLoading = true
        errorMessage = nil
        do {
            let list = try await journalService.fetchSubjects(term: selectedTerm)
            self.subjects = list
            self.lastSyncDescription = await store.formattedLastSync(key: "subjects_term_\(selectedTerm)")
            self.isOfflineMode = false
            isLoading = false
        } catch {
            if let cached = await store.loadSubjects(term: selectedTerm), !cached.isEmpty {
                self.subjects = cached
                self.isOfflineMode = true
                self.lastSyncDescription = await store.formattedLastSync(key: "subjects_term_\(selectedTerm)")
            } else {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    public func toggleSubjectHidden(_ subject: Subject) async {
        let newHidden = !subject.isHidden
        await journalService.setSubjectHidden(disciplineId: subject.id, term: selectedTerm, hidden: newHidden)
        if let idx = subjects.firstIndex(where: { $0.id == subject.id }) {
            subjects[idx].isHidden = newHidden
        }
    }

    private var termLoadTask: Task<Void, Never>?

    public func selectTerm(_ term: Int) async {
        termLoadTask?.cancel()
        self.selectedTerm = term
        UserDefaults.standard.set(term, forKey: "selected_term_id")
        self.currentJournal = nil
        self.activeSubject = nil
        self.subjects = [] // Immediate reset: don't show old semester subjects as new!
        self.isLoading = true
        self.errorMessage = nil

        let task = Task { [weak self, term] in
            guard let self = self else { return }
            do {
                let list = try await self.journalService.fetchSubjects(term: term)
                guard !Task.isCancelled else { return }
                let syncText = await self.store.formattedLastSync(key: "subjects_term_\(term)")
                await MainActor.run {
                    if self.selectedTerm == term {
                        self.subjects = list
                        self.lastSyncDescription = syncText
                        self.isOfflineMode = false
                        self.isLoading = false
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                let cached = await self.store.loadSubjects(term: term)
                let syncText = await self.store.formattedLastSync(key: "subjects_term_\(term)")
                await MainActor.run {
                    if self.selectedTerm == term {
                        if let cached = cached, !cached.isEmpty {
                            self.subjects = cached
                            self.isOfflineMode = true
                            self.lastSyncDescription = syncText
                        } else {
                            self.errorMessage = error.localizedDescription
                        }
                        self.isLoading = false
                    }
                }
            }
        }
        termLoadTask = task
        await task.value
    }

    public func changeTerm(_ term: Int) async {
        await selectTerm(term)
    }

    private var journalLoadTask: Task<Void, Never>?
    /// Вызывается, когда журнал готов к показу (кэш или сеть) — JournalView синхронизирует баллы.
    public var onContentReady: (() -> Void)?
    private var contentNotified: Bool = false

    public func loadJournal(for subject: Subject) async {
        await loadJournal(for: subject, forceRefresh: false)
    }

    /// Схема stale-while-revalidate: сначала мгновенно показываем локальный кэш (если есть),
    /// затем обновляем с сервера. Жёсткого TTL нет — приоритет актуальности оценок.
    public func loadJournal(for subject: Subject, forceRefresh: Bool) async {
        // Защита от гонки при быстром переключении дисциплин: старый запрос отменяется,
        // его результаты не применяются (аудит 4.2 / п.2.8 ТЗ).
        journalLoadTask?.cancel()
        self.activeSubject = subject
        self.activeCheckpointNotices = []
        errorMessage = nil
        contentNotified = false

        let isCourseWork = subject.isCourseWork
        let term = selectedTerm

        // 1. Stale: мгновенно показываем локальный кэш, если он есть.
        let cached = !forceRefresh ? await store.loadJournal(disciplineId: subject.id, term: selectedTerm) : nil
        // Пока читали кэш, могла начаться загрузка другой дисциплины — не перебиваем её.
        guard activeSubject?.id == subject.id, term == selectedTerm else { return }
        if let cached {
            self.currentJournal = cached
            self.isOfflineMode = false
            let drafts = await store.loadDrafts()
            if activeSubject?.id == subject.id {
                self.activeDraft = drafts[subject.id]
            }
            isLoading = false
            // Черновик/фактические баллы синхронизируются сразу после показа кэша,
            // чтобы правки пользователя во время сетевого обновления не затирались.
            onContentReady?()
            contentNotified = true
        } else {
            self.currentJournal = nil
            isLoading = true
        }

        // 2. Revalidate: обновление с сервера (всегда — жёсткого TTL нет, приоритет актуальности).
        let task = Task { [weak self, subject, isCourseWork, term] in
            guard let self else { return }
            await self.refreshJournalFromNetwork(for: subject, term: term, isCourseWork: isCourseWork)
        }
        journalLoadTask = task
        // Отмена внешнего контекста (уход с экрана, .task) пробрасывается в фоновую загрузку.
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        // Кэша не было: контент готов после сетевой загрузки или ошибки (sync сам проверит journal != nil).
        if !contentNotified {
            onContentReady?()
        }
        // journalLoadTask сознательно не обнуляем: при быстром переключении дисциплин
        // новый вызов отменит актуальную задачу, а завершённая Task безвредна.
    }

    private func refreshJournalFromNetwork(for subject: Subject, term: Int, isCourseWork: Bool) async {
        do {
            let journal = try await journalService.fetchJournal(disciplineId: subject.disciplineId, term: term, isCourseWork: isCourseWork)
            guard !Task.isCancelled, activeSubject?.id == subject.id, term == selectedTerm else { return }
            self.currentJournal = journal

            let latestRating = journal.factRating
            if let subjectIndex = subjects.firstIndex(where: { $0.id == subject.id }) {
                subjects[subjectIndex].rating = latestRating
            }
            let uId = effectiveUserId
            if !uId.isEmpty {
                // Общий рейтинг семестра — среднее по последним ИЗВЕСТНЫМ рейтингам дисциплин
                // (локальная история журналов), а не по списку из API ЮУрГУ: там баллы обновляются
                // только по контрольным неделям, поэтому общий рейтинг «прыгал» вверх-вниз при
                // открытии разных дисциплин без изменения оценок.
                let termIds = Set(subjects.filter { !$0.isHidden && $0.termNumber == term }.map(\.id))
                var ratingsById: [String: Double] = [:]
                for item in await store.loadSemesterHistory() {
                    guard let sid = item.subjectId, termIds.contains(sid) else { continue }
                    ratingsById[sid] = item.rating
                }
                // Только что загруженный журнал — самый свежий источник по текущей дисциплине.
                if latestRating > 0 {
                    ratingsById[subject.id] = latestRating
                }

                // Запись истории: дисциплина + общий рейтинг семестра одним POST (см. SupabaseService.recordRatingPoints).
                // Учитываем только дисциплины с ненулевым рейтингом, чтобы неоткрытые журналы не роняли средний балл.
                let activeRatings = ratingsById.values.filter { $0 > 0 }
                if !activeRatings.isEmpty {
                    let overall = activeRatings.reduce(0, +) / Double(activeRatings.count)
                    await supabase.recordRatingPoints(
                        [(subjectId: subject.id, rating: latestRating), (subjectId: nil, rating: overall)],
                        userId: uId,
                        term: term
                    )
                } else if latestRating > 0 {
                    await supabase.recordRatingPoint(userId: uId, term: term, subjectId: subject.id, rating: latestRating)
                }
            }

            // Загрузка сохраненного плана моделирования
            let drafts = await store.loadDrafts()

            // Отслеживание изменений контрольных точек (весов и снижений баллов)
            let notices = await store.checkAndRecordCheckpointChanges(
                subjectId: subject.id,
                subjectName: subject.disciplineName,
                currentItems: journal.allContinuousAssignments
            )

            // Фоновая синхронизация с Supabase (все типы контрольных точек: контроль, лабы, курсовые)
            let allEntries = journal.allContinuousAssignments
            let checkpoints = await supabase.syncSubjectData(
                subjectId: subject.disciplineId,
                subjectName: subject.disciplineName,
                teacherName: subject.instructor,
                entries: allEntries
            )
            let counts = await supabase.getMaterialsCountForSubject(subjectId: subject.disciplineId)

            // Экран мог быть уже закрыт или заменён другой дисциплиной — не применяем устаревший результат.
            guard !Task.isCancelled, activeSubject?.id == subject.id, term == selectedTerm else { return }

            if activeSubject?.id == subject.id {
                self.activeDraft = drafts[subject.id]
            }
            self.activeCheckpointNotices = notices
            if !checkpoints.isEmpty {
                func updateItems(_ list: inout [CheckpointItem]) {
                    for i in 0..<list.count {
                        if let cp = checkpoints.first(where: { $0.title == list[i].title }) {
                            list[i].backendId = cp.id
                            if let count = counts[cp.id] {
                                list[i].materialsCount = count
                            }
                        }
                    }
                }
                var updatedControl = journal.currentControl
                var updatedLabs = journal.labs
                var updatedCw = journal.courseWorksOrProjects
                updateItems(&updatedControl)
                updateItems(&updatedLabs)
                updateItems(&updatedCw)
                self.currentJournal?.currentControl = updatedControl
                self.currentJournal?.labs = updatedLabs
                self.currentJournal?.courseWorksOrProjects = updatedCw
            }

            isLoading = false
            if !contentNotified {
                onContentReady?()
                contentNotified = true
            }
        } catch is CancellationError {
            // Аудит 4.2: уход с экрана отменяет загрузку — это НЕ сетевая ошибка.
            return
        } catch let urlError as URLError where urlError.code == .cancelled {
            // URLSession возвращает URLError.cancelled при отмене запроса.
            return
        } catch {
            guard !Task.isCancelled, activeSubject?.id == subject.id, term == selectedTerm else { return }
            if let cached = await store.loadJournal(disciplineId: subject.id, term: term) {
                // Сервер недоступен: остаёмся на последнем сохранённом журнале (аудит 4.2 / п.2.4 ТЗ).
                self.currentJournal = cached
                self.isOfflineMode = true
                let drafts = await store.loadDrafts()
                self.activeDraft = drafts[subject.id]
                self.activeCheckpointNotices = await store.loadCheckpointNotices(subjectId: subject.id)
            } else {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    public func dismissCheckpointNotice(id: UUID) async {
        guard let subject = activeSubject else { return }
        await store.dismissCheckpointNotice(subjectId: subject.id, noticeId: id)
        withAnimation {
            activeCheckpointNotices.removeAll(where: { $0.id == id })
        }
    }

    public func savePlan(scores: [Double], bonus: Double, isExam: Bool, examScore: Double) async {
        guard let subject = activeSubject else { return }
        let plan = SavedPlan(
            disciplineId: subject.id,
            subjectName: subject.disciplineName,
            scores: scores,
            bonus: bonus,
            isExam: isExam,
            examScore: examScore
        )
        await store.saveDraft(plan)
        self.activeDraft = plan
    }

    public func revertPlan() async {
        guard let subject = activeSubject else { return }
        await store.removeDraft(disciplineId: subject.id)
        self.activeDraft = nil
    }

    public func updateSettings(_ newSettings: AppSettings) async {
        self.settings = newSettings
        await store.saveSettings(newSettings)
    }

    /// Явное обновление журнала пользователем (pull-to-refresh / кнопка): минуя stale-фазу,
    /// сразу с сервера. Кэш перезаписывается только валидным ответом (см. SupabaseService/LocalStore).
    public func refreshJournal() async {
        guard let subject = activeSubject else { return }
        await loadJournal(for: subject, forceRefresh: true)
    }
}
