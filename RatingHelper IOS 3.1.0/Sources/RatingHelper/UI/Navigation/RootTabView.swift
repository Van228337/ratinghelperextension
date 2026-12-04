import SwiftUI

extension Notification.Name {
    public static let scrollToTopTab = Notification.Name("scrollToTopTab")
}

/// Корневая навигация приложения.
///
/// Нижнее меню состоит ровно из четырёх пунктов слева направо:
/// 1. «Дисциплины» — главный экран;
/// 2. «Расписание» — существующий экран расписания;
/// 3. «QR» — действие, а не экран: пропуск открывается в один тап;
/// 4. «Ещё» — плитки «План», «Сводка» и «Настройки».
///
/// Вкладки используют системный `TabView`, поэтому на iOS 26 панель
/// рисуется нативным «стеклянным» tab bar без собственной подложки.
public struct RootTabView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedTab: Int = 0
    @State private var lastRealTab: Int = 0
    @State private var showingPass: Bool = false

    private enum Tab: Int {
        case subjects = 0
        case schedule = 1
        case pass = 2
        case more = 3
    }

    public init() {}

    public var body: some View {
        Group {
            if !appState.isLoggedIn {
                LoginView()
            } else {
                mainTabs
            }
        }
    }

    private var mainTabs: some View {
        TabView(selection: tabSelectionBinding) {
            SubjectsView()
                .tabItem {
                    Label("Дисциплины", systemImage: "books.vertical.fill")
                }
                .tag(Tab.subjects.rawValue)

            ScheduleView()
                .tabItem {
                    Label("Расписание", systemImage: "calendar")
                }
                .tag(Tab.schedule.rawValue)

            // Вкладка-действие: содержимое не показывается,
            // выбор сразу откатывается на прежнюю вкладку (см. onChange ниже).
            Color.clear
                .tabItem {
                    Label {
                        Text("QR")
                    } icon: {
                        // Монохромный template-образ: иконка QR окрашивается системой
                        // так же, как остальные невыбранные вкладки, без серых
                        // «иерархических» слоёв SF Symbol.
                        Image(uiImage: (UIImage(systemName: "qrcode") ?? UIImage())
                            .withRenderingMode(.alwaysTemplate))
                    }
                }
                .tag(Tab.pass.rawValue)

            MoreView()
                .tabItem {
                    Label("Ещё", systemImage: "ellipsis.circle")
                }
                .tag(Tab.more.rawValue)
        }
        .tint(AppTheme.susuBluePrimary)
        // Неудачный дополнительный вход в Moodle не влияет на основную сессию:
        // пользователю просто показывается отдельное понятное уведомление.
        .alert(
            "Вход в Moodle",
            isPresented: Binding(
                get: { appState.moodleNotice != nil },
                set: { if !$0 { appState.moodleNotice = nil } }
            )
        ) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text(appState.moodleNotice ?? "")
        }
        .onChange(of: selectedTab) { _, newTab in
            if newTab == Tab.pass.rawValue {
                showingPass = true
                selectedTab = lastRealTab
            } else {
                lastRealTab = newTab
            }
        }
        .fullScreenCover(isPresented: $showingPass) {
            PassView()
        }
    }

    /// Повторное нажатие по уже выбранной вкладке просит её корневой экран
    /// вернуться в самый верх — сама вкладка при этом не меняется.
    private var tabSelectionBinding: Binding<Int> {
        Binding(
            get: { selectedTab },
            set: { newValue in
                if newValue == selectedTab {
                    NotificationCenter.default.post(
                        name: .scrollToTopTab,
                        object: nil,
                        userInfo: ["tabIndex": newValue]
                    )
                }
                selectedTab = newValue
            }
        )
    }
}
