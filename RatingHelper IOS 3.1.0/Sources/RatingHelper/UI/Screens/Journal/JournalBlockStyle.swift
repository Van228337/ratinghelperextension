import SwiftUI

/// Единый стиль блоков экрана журнала: фон, скругление 16, внутренние отступы 16,
/// боковой отступ экрана 16. Вложенных фонов внутри блока быть не должно.
struct JournalBlockStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .padding(.horizontal, 16)
    }
}

extension View {
    func journalBlock() -> some View {
        modifier(JournalBlockStyle())
    }
}
