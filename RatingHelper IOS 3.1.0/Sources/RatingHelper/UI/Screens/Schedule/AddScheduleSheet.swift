import SwiftUI

/// Поиск расписания по группе, преподавателю или аудитории.
/// Результаты приходят из `Schedule/SearchSchedules`; выбранный элемент
/// сохраняется в список «Мои расписания» и сразу становится активным.
public struct AddScheduleSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    @State private var isSearching: Bool = false
    @State private var results: [ScheduleSearchResult] = []
    @State private var searchError: String? = nil
    @State private var searchPerformed: Bool = false

    public let onAdd: (ScheduleSearchResult) -> Void

    public init(onAdd: @escaping (ScheduleSearchResult) -> Void) {
        self.onAdd = onAdd
    }

    /// Минимальная длина запроса — как на сайте (2 символа).
    private var isQueryLongEnough: Bool {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Группа, преподаватель или аудитория", text: $searchText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { Task { await performSearch() } }
                        .accessibilityLabel("Поиск расписания")
                }

                if isSearching {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Ищем расписания...")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .listRowBackground(Color.clear)
                    }
                } else if let err = searchError {
                    Section {
                        ContentUnavailableView {
                            Label("Поиск не удался", systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(err)
                        } actions: {
                            Button("Повторить") {
                                Task { await performSearch() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.susuBluePrimary)
                        }
                        .listRowBackground(Color.clear)
                    }
                } else if results.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label(
                                searchPerformed ? "Ничего не найдено" : "Поиск расписаний",
                                systemImage: searchPerformed ? "magnifyingglass" : "calendar.badge.plus"
                            )
                        } description: {
                            Text(searchPerformed
                                 ? "Проверьте написание: группа, фамилия преподавателя или номер аудитории."
                                 : "Введите не менее 2 символов. Расписание группы, преподавателя или аудитории добавится в меню над календарём.")
                        }
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("Найдено: \(results.count)") {
                        ForEach(results) { result in
                            Button {
                                onAdd(result)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.fullName.isEmpty ? result.displayTitle : result.fullName)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Добавить расписание")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
            // Автопоиск с паузой 400 мс после окончания ввода; предыдущая
            // задача отменяется автоматически (.task(id:)).
            .task(id: searchText) {
                guard isQueryLongEnough else {
                    if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        results = []
                        searchError = nil
                        searchPerformed = false
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                await performSearch()
            }
        }
    }

    private func performSearch() async {
        guard isQueryLongEnough, !Task.isCancelled else { return }
        isSearching = true
        searchError = nil
        do {
            let found = try await SusuScheduleService.shared.searchSchedules(searchValue: searchText)
            // Задача отменена (текст изменился) — не показывать устаревший результат.
            guard !Task.isCancelled else { return }
            results = found
            searchPerformed = true
        } catch {
            // Стирание символов отменяет запрос (URLError -999) — это не ошибка,
            // молча ждём следующий поиск.
            if Task.isCancelled { return }
            results = []
            searchError = error.localizedDescription
            searchPerformed = true
        }
        isSearching = false
    }
}

/// Управление сохранёнными расписаниями: удаление свайпом или в режиме правки.
/// Удаление активного расписания возвращает экран к группе из сессии.
public struct ManageSchedulesSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var schedules: [ScheduleSearchResult]
    @Binding var activeScheduleId: String?
    /// Вызывается, если активное расписание было удалено: экран перезагружает расписание группы.
    public let onActiveDeleted: () -> Void

    public init(
        schedules: Binding<[ScheduleSearchResult]>,
        activeScheduleId: Binding<String?>,
        onActiveDeleted: @escaping () -> Void
    ) {
        self._schedules = schedules
        self._activeScheduleId = activeScheduleId
        self.onActiveDeleted = onActiveDeleted
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(schedules) { schedule in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(schedule.displayTitle)
                                .font(.body.weight(.medium))
                            if schedule.id == activeScheduleId {
                                Text("активно")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(AppTheme.susuBluePrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AppTheme.susuBluePrimary.opacity(0.12), in: Capsule())
                            }
                        }
                        if !schedule.subtitle.isEmpty {
                            Text(schedule.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .onDelete(perform: deleteSchedules)
            }
            .navigationTitle("Мои расписания")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    EditButton()
                }
            }
        }
    }

    private func deleteSchedules(at offsets: IndexSet) {
        let removedIds = Set(offsets.map { schedules[$0].id })
        schedules.remove(atOffsets: offsets)
        let updated = schedules
        Task {
            await LocalStore.shared.saveSavedSchedules(updated)
            if let active = activeScheduleId, removedIds.contains(active) {
                activeScheduleId = nil
                await LocalStore.shared.saveActiveScheduleId(nil)
                onActiveDeleted()
            }
        }
    }
}
