import SwiftUI

public struct ProgressRingView: View {
    public let value: Double
    public var label: String? = nil
    /// Тип контроля предмета: у зачёта зелёный с 59.01 (ниже — красный),
    /// у оценочных — шкала 2/3/4/5. nil — прежняя оценочная шкала.
    public var assessmentType: AssessmentType? = nil
    /// Предмет без журнала: серое пустое кольцо с прочерком вместо красных «0%»,
    /// чтобы отсутствие данных не выглядело задолженностью.
    public var isPlaceholder: Bool = false

    @ScaledMetric(relativeTo: .body) private var scaledSize: CGFloat = 56
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var clampedValue: Double {
        max(0.0, min(100.0, value))
    }

    private var gradeColor: Color {
        if isPlaceholder { return Color(uiColor: .systemGray3) }
        return AcademicEvaluation.ratingColor(percentage: clampedValue, assessmentType: assessmentType)
    }

    /// Базовый размер 56 pt, масштабируется с Dynamic Type в пределах 52…72 pt.
    private var ringSize: CGFloat {
        min(max(scaledSize, 52), 72)
    }

    private let lineWidth: CGFloat = 6

    /// Текст не должен касаться дуги: не шире 0,9 внутреннего диаметра.
    private var maxTextWidth: CGFloat {
        (ringSize - lineWidth) * 0.9
    }

    private var valueText: String {
        isPlaceholder ? "–" : String(format: "%.1f%%", clampedValue)
    }

    public var body: some View {
        VStack(spacing: 4) {
            if let label = label {
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
            }

            if dynamicTypeSize.isAccessibilitySize {
                ring
                valueLabel
            } else {
                ZStack {
                    ring
                    valueLabel
                        .frame(maxWidth: maxTextWidth)
                }
            }
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .stroke(Color(.systemGray5), lineWidth: lineWidth)
            Circle()
                .trim(from: 0.0, to: isPlaceholder ? 0 : CGFloat(clampedValue / 100.0))
                .stroke(
                    gradeColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.35), value: clampedValue)
        }
        .frame(width: ringSize, height: ringSize)
    }

    private var valueLabel: some View {
        Text(valueText)
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundColor(isPlaceholder ? .secondary : .primary)
    }
}
