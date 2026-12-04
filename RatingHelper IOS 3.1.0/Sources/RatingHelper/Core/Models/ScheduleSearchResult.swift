import Foundation

/// Тип расписания: определяет endpoint загрузки — как на сайте ЮУрГУ,
/// где выбор делается по флагам isLecturer / isRoom из результата поиска.
public enum ScheduleTargetKind: String, Codable, Sendable {
    case group
    case instructor
    case room
}

/// Элемент результатов поиска расписаний (`Schedule/SearchSchedules`).
/// Поля повторяют ответ API (id, fullName, shortName, description,
/// shortDescription, isLecturer, isRoom); декодирование защитное.
public struct ScheduleSearchResult: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let fullName: String
    public let shortName: String
    public let description: String?
    public let shortDescription: String?
    public let isLecturer: Bool
    public let isRoom: Bool

    public var kind: ScheduleTargetKind {
        isLecturer ? .instructor : (isRoom ? .room : .group)
    }

    enum CodingKeys: String, CodingKey {
        case id, fullName, shortName, description, shortDescription
        case isLecturer, isRoom
    }

    public init(
        id: String,
        fullName: String,
        shortName: String,
        description: String? = nil,
        shortDescription: String? = nil,
        isLecturer: Bool = false,
        isRoom: Bool = false
    ) {
        self.id = id
        self.fullName = fullName
        self.shortName = shortName
        self.description = description
        self.shortDescription = shortDescription
        self.isLecturer = isLecturer
        self.isRoom = isRoom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        fullName = (try? c.decodeIfPresent(String.self, forKey: .fullName)) ?? ""
        shortName = (try? c.decodeIfPresent(String.self, forKey: .shortName)) ?? ""
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        shortDescription = try? c.decodeIfPresent(String.self, forKey: .shortDescription)
        isLecturer = (try? c.decodeIfPresent(Bool.self, forKey: .isLecturer)) ?? false
        isRoom = (try? c.decodeIfPresent(Bool.self, forKey: .isRoom)) ?? false
    }

    /// Короткое имя для шапки и меню (полное имя преподавателя может быть
    /// длинным: в шапке показываем с усечением, целиком имя видно в меню).
    public var displayTitle: String {
        let preferred = shortName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preferred.isEmpty { return preferred }
        return fullName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Подпись второй строки — как на сайте: для группы это школа и курс,
    /// для преподавателя и аудитории — description (кафедра/корпус).
    public var subtitle: String {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        switch kind {
        case .group:
            let parts = [clean(description), clean(shortDescription)].compactMap { $0 }
            return parts.joined(separator: " · ")
        case .instructor, .room:
            return clean(description) ?? clean(shortDescription) ?? ""
        }
    }
}
