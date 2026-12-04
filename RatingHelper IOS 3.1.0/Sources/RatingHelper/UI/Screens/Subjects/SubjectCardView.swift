import SwiftUI

public struct SubjectCardView: View {
    public let subject: Subject
    public let onToggleArchive: () -> Void

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(subject.disciplineName)
                    .font(.headline)
                    .foregroundColor(subject.hasJournal ? .primary : .secondary)
                    .lineLimit(3)

                if !subject.hasJournal {
                    Text("Журнал недоступен")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(AppTheme.dangerRed)
                }

                if !subject.instructor.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 16))
                            .foregroundColor(.secondary)
                        Text(subject.instructor)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ProgressRingView(value: subject.rating, assessmentType: subject.assessmentType, isPlaceholder: !subject.hasJournal)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                onToggleArchive()
            } label: {
                Label(subject.isHidden ? "Восстановить" : "В архив", systemImage: subject.isHidden ? "tray.and.arrow.up.fill" : "archivebox.fill")
            }
            .tint(subject.isHidden ? AppTheme.susuBluePrimary : Color(uiColor: .systemGray))
        }
    }
}
