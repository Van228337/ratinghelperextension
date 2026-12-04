import SwiftUI

public struct ScheduleView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lessons: [ScheduleLesson] = []
    @State private var selectedDate: Date = Date()
    @State private var stripReferenceDate: Date = Date()
    /// День, на котором стоит горизонтальный пейджер (начало суток —
    /// в этом же виде хранятся id страниц).
    @State private var pagedDay: Date? = SusuScheduleService.susuCalendar.startOfDay(for: Date())
    @State private var isLoading: Bool = false
    @State private var isOffline: Bool = false
    @State private var lastSync: String? = nil
    @State private var errorMessage: String? = nil

    // Мультирасписание: сохранённые варианты (группы, преподаватели, аудитории)
    // и активный выбор. nil = группа студента из сессии.
    @State private var savedSchedules: [ScheduleSearchResult] = []
    @State private var activeScheduleId: String? = nil
    @State private var showingAddSchedule: Bool = false
    @State private var showingManageSchedules: Bool = false

    /// Ширина колонки времени: одинаковая для всех занятий, растёт с Dynamic Type.
    @ScaledMetric(relativeTo: .subheadline) private var timeColumnWidth: CGFloat = 52

    /// Текст и иконки поверх акцентной заливки. В тёмной теме акцент светлый,
    /// поэтому белый текст на нём нечитаем — берём тёмный системный.
    private var onAccentColor: Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark ? .black : .white
        })
    }

    /// Текст офлайн-баннера: контраст ≥ 4,5:1 на 12 % заливке warningOrange.
    private var offlineTextColor: Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 1.0, green: 0.70, blue: 0.25, alpha: 1.0)
                : UIColor(red: 0.60, green: 0.32, blue: 0.0, alpha: 1.0)
        })
    }

    private var calendar: Calendar {
        SusuScheduleService.susuCalendar
    }

    private var currentGroupId: String? {
        appState.session?.studentProfile?.groupId
    }

    /// Активный идентификатор расписания: выбранный вариант или группа из сессии.
    private var effectiveGroupId: String? {
        if let id = activeScheduleId, !id.isEmpty { return id }
        return currentGroupId
    }

    /// Подпись в шапке. Полное имя преподавателя может не влезать в одну строку,
    /// поэтому показываем shortName с усечением, а полное имя видно в меню и в результатах поиска.
    private var activeScheduleTitle: String {
        if let id = activeScheduleId,
           let saved = savedSchedules.first(where: { $0.id == id }) {
            return saved.displayTitle
        }
        return currentGroupName
    }

    /// Тип активного расписания: по нему выбирается endpoint загрузки
    /// (группа / преподаватель / аудитория).
    private var activeKind: ScheduleTargetKind {
        if let id = activeScheduleId,
           let saved = savedSchedules.first(where: { $0.id == id }) {
            return saved.kind
        }
        return .group
    }

    private var currentGroupName: String {
        appState.session?.studentProfile?.groupName ?? "ЮУрГУ"
    }

    private var selectedDateString: String {
        SusuScheduleService.formatDateString(selectedDate)
    }

    private var todayDateString: String {
        SusuScheduleService.todayDateString()
    }

    private var weekDays: [Date] {
        let cal = calendar
        guard let weekInterval = cal.dateInterval(of: .weekOfYear, for: stripReferenceDate) else {
            return [stripReferenceDate]
        }
        var days: [Date] = []
        for i in 0..<7 {
            if let d = cal.date(byAdding: .day, value: i, to: weekInterval.start) {
                days.append(d)
            }
        }
        return days
    }

    private func lessons(on date: Date) -> [ScheduleLesson] {
        let key = SusuScheduleService.formatDateString(date)
        return lessons
            .filter { $0.eventDate == key }
            .sorted { $0.beginTime < $1.beginTime }
    }

    /// Страницы пейджера: год назад … год вперёд от текущих суток.
    /// Даты — начала суток, чтобы совпадать с id страниц.
    private var pageDates: [Date] {
        let cal = calendar
        let today = cal.startOfDay(for: Date())
        return (-365...365).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }

    // Аудит 3.2: переиспользуемые статические форматтеры заголовка месяца.
    private static let monthTitleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = SusuScheduleService.susuCalendar.timeZone
        return f
    }()

    private var visibleMonthYearTitle: String {
        guard let first = weekDays.first, let last = weekDays.last else { return "" }
        let fMonth = calendar.component(.month, from: first)
        let lMonth = calendar.component(.month, from: last)
        let fYear = calendar.component(.year, from: first)
        let lYear = calendar.component(.year, from: last)

        let formatter = Self.monthTitleFormatter

        if fMonth == lMonth && fYear == lYear {
            formatter.dateFormat = "LLLL yyyy"
            return formatter.string(from: first).capitalized
        } else if fYear == lYear {
            formatter.dateFormat = "LLL"
            let m1 = formatter.string(from: first).capitalized
            let m2 = formatter.string(from: last).capitalized
            return "\(m1) – \(m2) \(fYear)"
        } else {
            formatter.dateFormat = "LLL yyyy"
            let m1 = formatter.string(from: first).capitalized
            let m2 = formatter.string(from: last).capitalized
            return "\(m1) – \(m2)"
        }
    }

    private var isViewingCurrentWeek: Bool {
        calendar.isDate(stripReferenceDate, equalTo: Date(), toGranularity: .weekOfYear)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                Divider()

                if isOffline {
                    offlineBanner
                }

                dayPager
            }
            .background(AppTheme.background)
            .navigationTitle("Расписание")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Компактный заголовок: «Расписание» — основной, активное расписание —
                // вторичный текст с шевроном. Тап открывает меню переключения.
                ToolbarItem(placement: .principal) {
                    Menu {
                        scheduleMenu
                    } label: {
                        // Важно: внутри Menu иерархические стили (.primary/.secondary)
                        // разворачиваются в tint кнопки, поэтому используем конкретные цвета.
                        VStack(spacing: 1) {
                            Text("Расписание")
                                .font(.headline)
                                .foregroundStyle(Color.primary)
                            HStack(spacing: 3) {
                                Text(activeScheduleTitle)
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Расписание, \(activeScheduleTitle)")
                    .accessibilityHint("Нажмите, чтобы сменить расписание")
                }

                ToolbarItem(placement: .topBarLeading) {
                    refreshButton
                }

                ToolbarItem(placement: .topBarTrailing) {
                    todayButton
                }
            }
            .task {
                savedSchedules = await LocalStore.shared.loadSavedSchedules()
                activeScheduleId = await LocalStore.shared.loadActiveScheduleId()
                await loadSchedule(forceRefresh: false)
            }
            .sheet(isPresented: $showingAddSchedule) {
                AddScheduleSheet { result in
                    Task { await addSchedule(result) }
                }
            }
            .sheet(isPresented: $showingManageSchedules) {
                ManageSchedulesSheet(
                    schedules: $savedSchedules,
                    activeScheduleId: $activeScheduleId
                ) {
                    Task { await loadSchedule(forceRefresh: false) }
                }
            }
        }
    }

    // MARK: - Schedule switcher menu

    /// Меню расписаний: «Моя группа» (из сессии), сохранённые варианты,
    /// добавление и управление списком.
    @ViewBuilder
    private var scheduleMenu: some View {
        Button {
            switchSchedule(to: nil)
        } label: {
            if activeScheduleId == nil {
                Label(currentGroupName, systemImage: "checkmark")
            } else {
                Text(currentGroupName)
            }
        }

        if !savedSchedules.isEmpty {
            Divider()
            ForEach(savedSchedules) { schedule in
                Button {
                    switchSchedule(to: schedule.id)
                } label: {
                    if activeScheduleId == schedule.id {
                        Label(schedule.displayTitle, systemImage: "checkmark")
                    } else {
                        Text(schedule.displayTitle)
                    }
                }
            }
        }

        Divider()
        Button {
            showingAddSchedule = true
        } label: {
            Label("Добавить расписание", systemImage: "plus")
        }

        if !savedSchedules.isEmpty {
            Button {
                showingManageSchedules = true
            } label: {
                Label("Изменить список", systemImage: "checklist")
            }
        }
    }

    private func switchSchedule(to id: String?) {
        guard id != activeScheduleId else { return }
        activeScheduleId = id
        lessons = []
        errorMessage = nil
        Task {
            await LocalStore.shared.saveActiveScheduleId(id)
            await loadSchedule(forceRefresh: false)
        }
    }

    private func addSchedule(_ result: ScheduleSearchResult) async {
        // Дубликат по id заменяем: у расписания может измениться подпись.
        savedSchedules.removeAll { $0.id == result.id }
        savedSchedules.append(result)
        await LocalStore.shared.saveSavedSchedules(savedSchedules)
        switchSchedule(to: result.id)
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 6) {
            monthRow
            weekStrip
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(AppTheme.background)
    }

    private var monthRow: some View {
        HStack(spacing: 4) {
            weekArrow(systemImage: "chevron.left", label: "Предыдущая неделя") {
                animate(.easeInOut(duration: 0.25)) {
                    stripReferenceDate = calendar.date(byAdding: .day, value: -7, to: stripReferenceDate) ?? stripReferenceDate
                }
            }

            Text(visibleMonthYearTitle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            weekArrow(systemImage: "chevron.right", label: "Следующая неделя") {
                animate(.easeInOut(duration: 0.25)) {
                    stripReferenceDate = calendar.date(byAdding: .day, value: 7, to: stripReferenceDate) ?? stripReferenceDate
                }
            }

            if !isViewingCurrentWeek {
                Button {
                    animate(.easeInOut(duration: 0.25)) {
                        stripReferenceDate = Date()
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.susuBluePrimary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("К текущей неделе")
            }
        }
        .padding(.horizontal, 8)
    }

    private func weekArrow(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.susuBluePrimary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private var weekStrip: some View {
        HStack(spacing: 6) {
            ForEach(weekDays, id: \.self) { date in
                dayCell(for: date)
            }
        }
        .padding(.horizontal, 12)
    }

    private func dayCell(for date: Date) -> some View {
        let dateStr = SusuScheduleService.formatDateString(date)
        let isSelected = (dateStr == selectedDateString)
        let isToday = (dateStr == todayDateString)

        return Button {
            // Пейджер сам анимирует переход на выбранный день.
            animate(.easeInOut(duration: 0.3)) {
                pagedDay = calendar.startOfDay(for: date)
            }
        } label: {
            VStack(spacing: 5) {
                Text(weekdayShortName(for: date))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? onAccentColor : .secondary)

                Text(dayNumber(for: date))
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? onAccentColor : (isToday ? AppTheme.susuBluePrimary : .primary))
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(Rectangle())
            .background(
                isSelected ? AppTheme.susuBluePrimary : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(for: date, isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Content

    /// Настоящий горизонтальный пейджер дней: жест, инерция и снап —
    /// системные, поэтому день едет вслед за пальцем, а не «перескакивает».
    private var dayPager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(pageDates, id: \.self) { date in
                    dayPage(for: date)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $pagedDay)
        .scrollIndicators(.hidden)
        // Начальная позиция — сегодняшняя страница (середина симметричного диапазона).
        .defaultScrollAnchor(.center)
        .onChange(of: pagedDay) { _, newDay in
            guard let newDay else { return }
            selectedDate = newDay
            ensureVisibleInStrip(newDay)
        }
    }

    @ViewBuilder
    private func dayPage(for date: Date) -> some View {
        if isLoading && lessons.isEmpty {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.large)
                Text("Загрузка расписания…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let err = errorMessage, lessons.isEmpty {
            ContentUnavailableView {
                Label("Не удалось загрузить расписание", systemImage: "exclamationmark.triangle")
            } description: {
                Text(err)
            } actions: {
                Button("Повторить попытку") {
                    Task { await loadSchedule(forceRefresh: true) }
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.susuBluePrimary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            lessonsList(for: date)
        }
    }

    private var offlineBanner: some View {
        Label("Офлайн-режим • Синхронизировано: \(lastSync ?? "ранее")", systemImage: "wifi.slash")
            .font(.caption.weight(.medium))
            .foregroundStyle(offlineTextColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 12)
            .background(AppTheme.warningOrange.opacity(0.12))
            .accessibilityElement(children: .combine)
    }

    // MARK: - Lessons list

    private func lessonsList(for date: Date) -> some View {
        let dayLessons = lessons(on: date)
        let isCurrentPage = SusuScheduleService.formatDateString(date) == selectedDateString

        return ScrollViewReader { scrollProxy in
            List {
                if dayLessons.isEmpty {
                    ContentUnavailableView {
                        Label("Занятий нет", systemImage: "calendar")
                    } description: {
                        Text("В этот день пар нет")
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .id("schedule_empty")
                } else {
                    ForEach(dayLessons) { lesson in
                        lessonRow(lesson)
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                            // Разделитель начинается после колонки времени — единая сетка.
                            .alignmentGuide(.listRowSeparatorLeading) { dims in
                                dims[.leading] + timeColumnWidth + 12
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(AppTheme.background)
            .refreshable {
                await loadSchedule(forceRefresh: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .scrollToTopTab)) { notif in
                // Реагирует только страница выбранного дня.
                guard isCurrentPage,
                      let tabIdx = notif.userInfo?["tabIndex"] as? Int,
                      tabIdx == 1 else { return }
                animate(.easeInOut(duration: 0.25)) {
                    if let first = dayLessons.first {
                        scrollProxy.scrollTo(first.id, anchor: .top)
                    } else {
                        scrollProxy.scrollTo("schedule_empty", anchor: .top)
                    }
                }
            }
        }
    }

    /// Строка занятия: слева время, в центре название/аудитория/тип/преподаватель.
    /// Все данные модели сохранены, строка не интерактивна (тап ничего не делает).
    private func lessonRow(_ lesson: ScheduleLesson) -> some View {
        HStack(alignment: .top, spacing: 12) {
            lessonTimeColumn(lesson)

            VStack(alignment: .leading, spacing: 5) {
                // Название и аудитория: аудитория всегда одной строкой и не конкурирует
                // с названием — при нехватке места переносится название.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(lesson.subject)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    lessonRoomText(lesson)
                }

                Label(lesson.eventType, systemImage: lesson.eventTypeIcon)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.susuBluePrimary)
                    .lineLimit(2)

                if !lesson.peopleLine.isEmpty {
                    Text(lesson.peopleLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(lessonAccessibilityLabel(lesson))
    }

    private func lessonTimeColumn(_ lesson: ScheduleLesson) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(String(lesson.beginTime.prefix(5)))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text(String(lesson.endTime.prefix(5)))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(width: timeColumnWidth, alignment: .leading)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func lessonRoomText(_ lesson: ScheduleLesson) -> some View {
        if lesson.instructors.first != nil || !(lesson.location ?? "").isEmpty {
            Text(lesson.displayLocation)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                // «110/3г», «632/3б», «ДОТ/ДОТ», «-/10M» — всегда в одну строку.
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
        } else {
            Text("—")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .layoutPriority(2)
        }
    }

    // MARK: - Day navigation

    private func ensureVisibleInStrip(_ targetDate: Date) {
        let cal = calendar
        guard let weekInterval = cal.dateInterval(of: .weekOfYear, for: stripReferenceDate) else { return }
        if targetDate < weekInterval.start || targetDate >= weekInterval.end {
            stripReferenceDate = targetDate
        }
    }

    // MARK: - Accessibility text

    /// Текст для VoiceOver: тип, время, предмет, преподаватель (или группы), аудитория.
    private func lessonAccessibilityLabel(_ lesson: ScheduleLesson) -> String {
        var parts: [String] = [lesson.eventType, lesson.formattedTimeRange, lesson.subject]
        if let instructor = lesson.instructors.first {
            parts.append(instructor.displayName)
            parts.append(instructor.displayLocation)
        } else {
            if let groups = lesson.groups, !groups.isEmpty {
                parts.append("группы: " + groups.joined(separator: ", "))
            }
            if let location = lesson.location, !location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                parts.append(location)
            } else {
                parts.append("Аудитория не указана")
            }
        }
        return parts.joined(separator: ", ")
    }

    // Аудит 3.3: переиспользуемый форматтер accessibility-меток дней.
    private static let dayAccessibilityFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = SusuScheduleService.susuCalendar.timeZone
        f.dateFormat = "EEEE, d MMMM"
        return f
    }()

    private func dayAccessibilityLabel(for date: Date, isSelected: Bool) -> String {
        var parts = [Self.dayAccessibilityFormatter.string(from: date)]
        if calendar.isDateInToday(date) {
            parts.append("сегодня")
        }
        if isSelected {
            parts.append("выбрано")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Toolbar buttons

    private var todayButton: some View {
        Button("Сегодня") {
            let today = calendar.startOfDay(for: Date())
            animate(.easeInOut(duration: 0.3)) {
                pagedDay = today
                stripReferenceDate = Date()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(AppTheme.susuBluePrimary)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityLabel("Сегодня")
        .accessibilityHint("Перейти к сегодняшнему дню")
    }

    private var refreshButton: some View {
        Button {
            Task { await loadSchedule(forceRefresh: true) }
        } label: {
            Group {
                if isLoading {
                    ProgressView()
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Обновить расписание")
        .accessibilityHint("Запросить расписание заново")
    }

    // MARK: - Helpers

    /// Анимация только при выключенном Reduce Motion.
    private func animate(_ animation: Animation = .default, _ body: () -> Void) {
        if reduceMotion {
            body()
        } else {
            withAnimation(animation, body)
        }
    }

    // Аудит 3.2: переиспользуемые статические форматтеры (создавались на каждую ячейку недели).
    // Форматы, локаль и таймзона прежние (calendar.timeZone == SusuScheduleService.susuCalendar.timeZone).
    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = SusuScheduleService.susuCalendar.timeZone
        return f
    }()

    private static let dayNumberFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d"
        f.timeZone = SusuScheduleService.susuCalendar.timeZone
        return f
    }()

    private func weekdayShortName(for date: Date) -> String {
        Self.weekdayFormatter.string(from: date).capitalized
    }

    private func dayNumber(for date: Date) -> String {
        Self.dayNumberFormatter.string(from: date)
    }

    // MARK: - Loading (logic unchanged)

    private func loadSchedule(forceRefresh: Bool) async {
        guard let gId = effectiveGroupId, !gId.isEmpty else {
            errorMessage = "Не найден идентификатор расписания. Выберите группу в меню сверху или войдите в учётную запись заново."
            return
        }

        isLoading = true
        errorMessage = nil
        do {
            let fetched = try await SusuScheduleService.shared.fetchSchedule(
                targetId: gId,
                kind: activeKind,
                forceRefresh: forceRefresh
            )
            // Сопоставление с дисциплинами осмысленно только для собственной группы:
            // у расписания преподавателя или аудитории предметы другие.
            let matched = activeScheduleId == nil
                ? SusuScheduleService.matchLessons(lessons: fetched, with: appState.subjects)
                : fetched
            self.lessons = matched
            self.isOffline = false
            self.lastSync = await LocalStore.shared.formattedLastSync(key: "schedule_\(gId)")
            isLoading = false
        } catch {
            if let cached = await LocalStore.shared.loadSchedule(groupId: gId), !cached.isEmpty {
                let matched = activeScheduleId == nil
                    ? SusuScheduleService.matchLessons(lessons: cached, with: appState.subjects)
                    : cached
                self.lessons = matched
                self.isOffline = true
                self.lastSync = await LocalStore.shared.formattedLastSync(key: "schedule_\(gId)")
            } else {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}
