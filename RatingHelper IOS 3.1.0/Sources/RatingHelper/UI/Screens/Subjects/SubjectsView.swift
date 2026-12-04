import SwiftUI

public struct SubjectsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTab: SubjectTab = .active
    @State private var searchText: String = ""
    @State private var scrollToTopRequests: Int = 0

    public enum SubjectTab: String, CaseIterable {
        case active = "Активные"
        case archived = "Архив"
    }

    /// Якорь нулевой строки списка — для возврата в самый верх на iOS 17.
    private static let listTopAnchor = "subjects_list_top_anchor"

    private var filteredSubjects: [Subject] {
        let list = appState.subjects.filter {
            selectedTab == .active ? !$0.isHidden : $0.isHidden
        }
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return list
        }
        let query = searchText.lowercased()
        return list.filter {
            $0.disciplineName.lowercased().contains(query) ||
            $0.instructor.lowercased().contains(query) ||
            $0.controlType.lowercased().contains(query)
        }
    }

    private var groupedSubjects: [(AssessmentType, [Subject])] {
        let order: [AssessmentType] = [.coursework, .exam, .zachet, .diffZachet, .practice, .courseProject, .unknown]
        return order.compactMap { type in
            let items = filteredSubjects.filter { $0.assessmentType == type }
            return items.isEmpty ? nil : (type, items)
        }
    }

    /// Статус синхронизации одной строкой — вместо отдельной полосы-разделителя.
    private var syncStatusText: String? {
        if appState.isOfflineMode {
            return "Офлайн-режим • Синхронизировано: \(appState.lastSyncDescription ?? "сохранено ранее")"
        }
        guard let sync = appState.lastSyncDescription else { return nil }
        return "Синхронизировано: \(sync)"
    }

    public var body: some View {
        NavigationStack {
            titledScreen
        }
        .onAppear {
            if appState.selectedArchiveTab == "archived" {
                selectedTab = .archived
            } else {
                selectedTab = .active
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            appState.setArchiveTab(newTab == .archived ? "archived" : "active")
        }
    }

    // MARK: - Слои экрана

    /// Заголовок «Дисциплины». На iOS 26+ семестр и архив — подзаголовок,
    /// управление — одним меню в правой части панели навигации.
    @ViewBuilder
    private var titledScreen: some View {
        if #available(iOS 26.0, *) {
            screenWithFilterMenu
                .navigationSubtitle(subtitleText)
        } else {
            screenWithFilterMenu
        }
    }

    private var screenWithFilterMenu: some View {
        topBarView
            .navigationTitle("Дисциплины")
            .toolbarTitleDisplayMode(.inlineLarge)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    filterMenu
                }
            }
    }

    private var subtitleText: String {
        selectedTab == .archived
            ? "Семестр \(appState.selectedTerm) · Архив"
            : "Семестр \(appState.selectedTerm)"
    }

    /// Одно меню: семестры 1…10 и переключатель «Активные / Архив».
    private var filterMenu: some View {
        Menu {
            termMenuItems

            Divider()

            ForEach(SubjectTab.allCases, id: \.self) { tab in
                Button {
                    selectedTab = tab
                } label: {
                    if selectedTab == tab {
                        Label(tab.rawValue, systemImage: "checkmark")
                    } else {
                        Text(tab.rawValue)
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.down")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Семестр и архив")
    }

    private var topBarView: some View {
        screen
            .searchable(text: $searchText, prompt: "Поиск предмета или преподавателя")
    }

    private var screen: some View {
        contentView
            .background(AppTheme.background.ignoresSafeArea())
    }

    @ViewBuilder
    private var contentView: some View {
        if appState.isLoading && appState.subjects.isEmpty {
            loadingState
        } else if filteredSubjects.isEmpty {
            emptyState
        } else {
            subjectsList
        }
    }

    /// Пункты выбора семестра для меню в панели навигации.
    @ViewBuilder
    private var termMenuItems: some View {
        ForEach(1...10, id: \.self) { term in
            Button {
                appState.selectedTerm = term
                Task {
                    await appState.changeTerm(term)
                }
            } label: {
                if term == appState.selectedTerm {
                    Label("Семестр \(term)", systemImage: "checkmark")
                } else {
                    Text("Семестр \(term)")
                }
            }
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .scaleEffect(1.2)
            Text("Загрузка дисциплин ЮУрГУ...")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: selectedTab == .active ? "books.vertical.fill" : "archivebox.fill")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text(selectedTab == .active ? "Нет активных дисциплин" : "Архив пуст")
                .font(.headline)
            Text(selectedTab == .active
                 ? "В этом семестре предметы не найдены или скрыты в архив."
                 : "Скрытые предметы появятся здесь.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var subjectsList: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(groupedSubjects, id: \.0) { group in
                    Section {
                        ForEach(group.1) { subject in
                            if subject.hasJournal {
                                NavigationLink {
                                    JournalView(subject: subject, appState: appState)
                                } label: {
                                    SubjectCardView(subject: subject) {
                                        Task {
                                            await appState.toggleSubjectHidden(subject)
                                        }
                                    }
                                }
                            } else {
                                SubjectCardView(subject: subject) {
                                    Task {
                                        await appState.toggleSubjectHidden(subject)
                                    }
                                }
                            }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Image(systemName: group.0.icon)
                                .font(.system(size: 16))
                            Text(group.0 == .unknown ? "Другие дисциплины" : group.0.rawValue)
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(group.0.badgeColor)
                        .id(group.0 == groupedSubjects.first?.0 ? "subjects_top_anchor" : group.0.rawValue)
                    } footer: {
                        // Статус синхронизации — внизу списка, чтобы не занимать место вверху.
                        if group.0 == groupedSubjects.last?.0, let syncStatusText {
                            HStack(spacing: 6) {
                                Image(systemName: appState.isOfflineMode ? "wifi.slash" : "checkmark.circle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(appState.isOfflineMode ? AppTheme.warningOrange : AppTheme.successGreen)

                                Text(syncStatusText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .id(group.0 == groupedSubjects.first?.0 ? Self.listTopAnchor : group.0.rawValue)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .refreshable {
                await appState.loadSubjects(forceRefresh: true)
            }
            .modifier(ScrollToTopOnRequest(trigger: scrollToTopRequests, reduceMotion: reduceMotion))
            .onReceive(NotificationCenter.default.publisher(for: .scrollToTopTab)) { notif in
                guard let tabIdx = notif.userInfo?["tabIndex"] as? Int, tabIdx == 0 else { return }
                scrollToTopRequests &+= 1
                if #unavailable(iOS 18.0) {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        proxy.scrollTo(Self.listTopAnchor, anchor: .top)
                    }
                }
            }
        }
    }
}

// MARK: - Возврат в самый верх по повторному нажатию вкладки

private struct ScrollToTopOnRequest: ViewModifier {
    let trigger: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.modifier(AvailableScrollToTop(trigger: trigger, reduceMotion: reduceMotion))
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct AvailableScrollToTop: ViewModifier {
    let trigger: Int
    let reduceMotion: Bool

    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onChange(of: trigger) { _, _ in
                if reduceMotion {
                    position.scrollTo(edge: .top)
                } else {
                    withAnimation(.snappy) {
                        position.scrollTo(edge: .top)
                    }
                }
            }
    }
}
