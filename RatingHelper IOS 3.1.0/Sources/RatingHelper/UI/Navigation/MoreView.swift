import SwiftUI

/// Вкладка «Ещё»: существующие разделы «План», «Сводка» и «Настройки»,
/// оформленные плитками (иконка + название) вместо длинного списка.
public struct MoreView: View {
    @EnvironmentObject private var appState: AppState

    private let columns: [GridItem] = [
        GridItem(.flexible(), spacing: 16),
        GridItem(.flexible(), spacing: 16)
    ]

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    NavigationLink {
                        TasksView(appState: appState, embedsNavigationStack: false)
                    } label: {
                        MoreTile(
                            title: "План",
                            systemImage: "checklist",
                            tint: AppTheme.susuBluePrimary
                        )
                    }
                    .accessibilityLabel("План")

                    if appState.settings.semesterDashboard {
                        NavigationLink {
                            SemesterDashboardView(embedsNavigationStack: false)
                        } label: {
                            MoreTile(
                                title: "Сводка",
                                systemImage: "chart.bar.xaxis",
                                tint: AppTheme.successGreen
                            )
                        }
                        .accessibilityLabel("Сводка")
                    }

                    NavigationLink {
                        TranscriptSettingsView()
                    } label: {
                        MoreTile(
                            title: "Выписка с оценками",
                            systemImage: "doc.richtext",
                            tint: AppTheme.warningOrange
                        )
                    }
                    .accessibilityLabel("Выписка с оценками")

                    NavigationLink {
                        SettingsView(embedsNavigationStack: false)
                    } label: {
                        MoreTile(
                            title: "Настройки",
                            systemImage: "gearshape.fill",
                            tint: Color(uiColor: .secondaryLabel)
                        )
                    }
                    .accessibilityLabel("Настройки")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(AppTheme.background.ignoresSafeArea())
            .navigationTitle("Ещё")
        }
    }
}

/// Плитка раздела: иконка в цветной плашке и название.
/// Вся плитка — одна зона нажатия не меньше 44×44 pt.
private struct MoreTile: View {
    let title: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(
                    tint.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )

            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
        .padding(16)
        .background(
            AppTheme.cardBackground,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
