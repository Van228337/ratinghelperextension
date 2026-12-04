import Foundation

public struct JournalData: Codable, Hashable, Sendable {
    public var disciplineId: String
    public var disciplineName: String
    public var term: Int
    public var currentRating: Double
    public var totalRating: Double
    public var currentControl: [CheckpointItem]
    public var bonuses: [CheckpointItem]
    public var attestation: [CheckpointItem]
    public var courseWorksOrProjects: [CheckpointItem]
    public var labs: [CheckpointItem]
    public var bonusInfo: BonusInfo
    public var lastUpdated: Date

    /// All graded assignments that contribute to continuous control (current control + labs + courseworks)
    public var allContinuousAssignments: [CheckpointItem] {
        currentControl + labs + courseWorksOrProjects
    }

    public init(
        disciplineId: String,
        disciplineName: String,
        term: Int,
        currentRating: Double,
        totalRating: Double,
        currentControl: [CheckpointItem],
        bonuses: [CheckpointItem],
        attestation: [CheckpointItem],
        courseWorksOrProjects: [CheckpointItem] = [],
        labs: [CheckpointItem] = [],
        bonusInfo: BonusInfo = BonusInfo(),
        lastUpdated: Date = Date()
    ) {
        self.disciplineId = disciplineId
        self.disciplineName = disciplineName
        self.term = term
        self.currentRating = currentRating
        self.totalRating = totalRating
        self.currentControl = currentControl
        self.bonuses = bonuses
        self.attestation = attestation
        self.courseWorksOrProjects = courseWorksOrProjects
        self.labs = labs
        self.bonusInfo = bonusInfo
        self.lastUpdated = lastUpdated
    }

    public static func from(raw: RawJournalResponse, disciplineId: String, term: Int) -> JournalData {
        let name = Subject.cleanName(raw.disciplineName ?? "Предмет")
        
        func mapRows(_ rows: [RawJournalRow]?, sectionType: String) -> [CheckpointItem] {
            guard let rows = rows else { return [] }
            return rows.compactMap { r -> CheckpointItem? in
                guard let title = r.name?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
                    return nil
                }
                return CheckpointItem(
                    title: title,
                    current: r.point ?? 0.0,
                    max: r.maxPoint ?? 0.0,
                    weight: r.weight ?? 0.0,
                    rating: r.rating ?? 0.0,
                    sectionType: sectionType
                )
            }
        }

        let currentControl = mapRows(raw.currentControl, sectionType: "currentControl")
        let bonuses = mapRows(raw.bonuses, sectionType: "bonuses")
        let attestation = mapRows(raw.attestation, sectionType: "attestation")
        let courseWorksOrProjects = mapRows(raw.courseWorksOrProjects, sectionType: "coursework")
        let labs = mapRows(raw.labs, sectionType: "labs")

        // Bonus calculation logic from website app.py
        var bonusPoints = 0.0
        var bonusRating = 0.0
        var ratios: [Double] = []

        for b in bonuses {
            bonusPoints += b.current
            bonusRating += b.rating
            if b.current > 0 && b.rating > 0 {
                ratios.append(b.rating / b.current)
            }
        }

        let percentPerPoint = ratios.isEmpty ? 0.0 : (ratios.reduce(0, +) / Double(ratios.count))
        let bonusInfo = BonusInfo(
            known: percentPerPoint > 0,
            percentPerPoint: percentPerPoint,
            detectedPoints: bonusPoints,
            detectedRating: bonusRating
        )

        return JournalData(
            disciplineId: disciplineId,
            disciplineName: name,
            term: term,
            currentRating: raw.currentRating ?? 0.0,
            totalRating: raw.totalRating ?? 0.0,
            currentControl: currentControl,
            bonuses: bonuses,
            attestation: attestation,
            courseWorksOrProjects: courseWorksOrProjects,
            labs: labs,
            bonusInfo: bonusInfo
        )
    }
}

public extension JournalData {
    /// Официальные бонусы журнала, переведённые в проценты рейтинга —
    /// та же логика, что и при первом открытии журнала в JournalView.
    var officialBonusRating: Double {
        guard bonusInfo.detectedPoints > 0 else { return 0 }
        return bonusInfo.known
            ? bonusInfo.detectedPoints * bonusInfo.percentPerPoint
            : bonusInfo.detectedPoints
    }

    /// Фактический рейтинг по данным журнала: расчёт тем же движком, что и на экране журнала
    /// (весовая доля закрытых работ + официальные бонусы). Поля totalRating/currentRating ЮУрГУ
    /// обновляются только при подтверждении контрольной недели и могут отставать от журнала.
    /// Если оценённых работ нет — откатываемся к значению ЮУрГУ.
    var factRating: Double {
        let entries = allContinuousAssignments
        guard !entries.isEmpty else {
            return totalRating > 0 ? totalRating : currentRating
        }
        return RatingCalculator.compute(
            entries: entries,
            scores: entries.map(\.current),
            bonus: officialBonusRating
        ).finalRating
    }
}
