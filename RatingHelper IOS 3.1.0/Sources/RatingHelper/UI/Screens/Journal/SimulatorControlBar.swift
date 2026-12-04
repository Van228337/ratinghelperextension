import SwiftUI

/// Панель быстрых действий симулятора: массовые баллы и сброс к факту.
/// Сохранение плана сюда не входит — за него отвечает отдельная кнопка,
/// которая зависит только от настройки «Сохранение планов моделирования».
public struct SimulatorControlBar: View {
    public let onRemainingMax: () -> Void
    public let onAllMax: () -> Void
    public let onReset: () -> Void

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    onRemainingMax()
                } label: {
                    Label("Остаток на max", systemImage: "bolt.fill")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.warningOrange)

                Button {
                    onAllMax()
                } label: {
                    Label("Всё на max", systemImage: "sparkles")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.successGreen)

                Button {
                    onReset()
                } label: {
                    Label("Сброс", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
}
