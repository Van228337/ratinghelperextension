import SwiftUI

public enum AcademicGrade: Int, Codable, CaseIterable, Sendable {
    case unsatisfactory = 2
    case satisfactory = 3
    case good = 4
    case excellent = 5

    public var title: String {
        switch self {
        case .excellent: return "Отлично (5)"
        case .good: return "Хорошо (4)"
        case .satisfactory: return "Удовлетворительно (3)"
        case .unsatisfactory: return "Незачёт / Долг (2)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .excellent: return "Отл (5)"
        case .good: return "Хор (4)"
        case .satisfactory: return "Удовл (3)"
        case .unsatisfactory: return "Долг (2)"
        }
    }

    public var threshold: Double {
        switch self {
        case .excellent: return 84.01
        case .good: return 74.01
        case .satisfactory: return 59.01
        case .unsatisfactory: return 0.0
        }
    }

    /// Цвет оценки. Адаптируется к теме: в светлой — тёмные варианты
    /// (контраст ≥ 4,5:1 на белом), в тёмной — яркие (читаемы на тёмном фоне).
    /// Жёлтый «4» пришёл на смену синему в новой палитре расширения.
    public var color: Color {
        switch self {
        case .excellent:
            return adaptive(light: Color(red: 0.08, green: 0.50, blue: 0.24),    // #15803d
                            dark: Color(red: 0.13, green: 0.77, blue: 0.37))     // #22c55e
        case .good:
            return adaptive(light: Color(red: 0.63, green: 0.38, blue: 0.03),    // #a16207 — жёлтый, читаемый на белом
                            dark: Color(red: 0.98, green: 0.80, blue: 0.08))     // #facc15
        case .satisfactory:
            return adaptive(light: Color(red: 0.76, green: 0.25, blue: 0.05),    // #c2410c
                            dark: Color(red: 0.98, green: 0.45, blue: 0.09))     // #f97316
        case .unsatisfactory:
            return adaptive(light: Color(red: 0.73, green: 0.11, blue: 0.11),    // #b91c1c
                            dark: Color(red: 0.94, green: 0.27, blue: 0.24))     // #ef4444
        }
    }

    private func adaptive(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    public static func from(percentage: Double) -> AcademicGrade {
        if percentage >= 84.01 {
            return .excellent
        } else if percentage >= 74.01 {
            return .good
        } else if percentage >= 59.01 {
            return .satisfactory
        } else {
            return .unsatisfactory
        }
    }

    public static func subtext(for percentage: Double, assessmentType: AssessmentType = .unknown) -> String {
        if assessmentType == .zachet {
            if percentage >= 59.01 {
                return "Зачёт получен! Минимальный порог 59.01% успешно преодолён."
            } else {
                let toNext = String(format: "%.1f", 59.01 - percentage)
                return "До зачёта не хватает \(toNext)%"
            }
        }

        let current = percentage
        if current >= 84.01 {
            return "Отличный результат по БРС! Сдача обеспечена."
        } else if current >= 74.01 {
            let toNext = String(format: "%.2f", 84.01 - current)
            return "До «Отлично (5)» не хватает \(toNext)%"
        } else if current >= 59.01 {
            let toNext = String(format: "%.2f", 74.01 - current)
            return "До «Хорошо (4)» не хватает \(toNext)%"
        } else {
            let toNext = String(format: "%.2f", 59.01 - current)
            let targetLabel = (assessmentType == .exam) ? "тройки (3)" : "сдачи"
            return "До \(targetLabel) не хватает \(toNext)%"
        }
    }
}

public struct AcademicEvaluation: Hashable, Sendable {
    public let rating: Double
    public let assessmentType: AssessmentType
    public let statusTitle: String
    public let shortLabel: String
    public let isPassed: Bool
    public let gradeValue: Int?
    public let progressToNext: String?
    public let color: Color

    public static func ratingColor(percentage: Double, assessmentType: AssessmentType?) -> Color {
        guard let type = assessmentType else {
            let p = percentage.isFinite ? max(0, percentage) : 0
            return AcademicGrade.from(percentage: p).color
        }
        // Зачёт: зелёный с 59.01, ниже — красный. Остальные типы — оценочная шкала.
        return evaluate(percentage: percentage, assessmentType: type).color
    }

    public static func evaluate(percentage: Double, assessmentType: AssessmentType) -> AcademicEvaluation {
        let current = percentage.isFinite ? max(0, percentage) : 0
        switch assessmentType {
        case .zachet:
            if current >= 59.01 {
                return AcademicEvaluation(
                    rating: current,
                    assessmentType: assessmentType,
                    statusTitle: "Зачтено",
                    shortLabel: "Зачёт",
                    isPassed: true,
                    gradeValue: nil,
                    progressToNext: nil,
                    color: AcademicGrade.excellent.color
                )
            } else {
                let toZachet = String(format: "%.1f", 59.01 - current)
                return AcademicEvaluation(
                    rating: current,
                    assessmentType: assessmentType,
                    statusTitle: "Не зачтено",
                    shortLabel: "Незачёт",
                    isPassed: false,
                    gradeValue: nil,
                    progressToNext: "До зачёта не хватает \(toZachet)%",
                    color: AcademicGrade.unsatisfactory.color
                )
            }
        case .exam, .diffZachet, .coursework, .courseProject, .practice, .unknown:
            let g = AcademicGrade.from(percentage: current)
            let subtext: String?
            if current >= 84.01 {
                subtext = "Отличный результат по БРС!"
            } else if current >= 74.01 {
                let toNext = String(format: "%.1f", 84.01 - current)
                subtext = "До «Отлично (5)» не хватает \(toNext)%"
            } else if current >= 59.01 {
                let toNext = String(format: "%.1f", 74.01 - current)
                subtext = "До «Хорошо (4)» не хватает \(toNext)%"
            } else {
                let toNext = String(format: "%.1f", 59.01 - current)
                let targetLabel = (assessmentType == .exam) ? "тройки (3)" : "сдачи (3)"
                subtext = "До \(targetLabel) не хватает \(toNext)%"
            }
            return AcademicEvaluation(
                rating: current,
                assessmentType: assessmentType,
                statusTitle: g.title,
                shortLabel: g.shortLabel,
                isPassed: current >= 59.01,
                gradeValue: g.rawValue,
                progressToNext: subtext,
                color: g.color
            )
        }
    }
}
