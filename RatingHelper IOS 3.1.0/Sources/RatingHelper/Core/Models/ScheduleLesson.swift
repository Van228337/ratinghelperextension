import Foundation

public struct ScheduleInstructor: Codable, Hashable, Sendable {
    public let name: String?
    public let roomId: String?
    public let location: String?

    enum CodingKeys: String, CodingKey {
        case name, roomId, location
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        if let s = try? c.decode(String.self, forKey: .roomId) {
            roomId = s
        } else if let i = try? c.decode(Int.self, forKey: .roomId) {
            roomId = String(i)
        } else {
            roomId = nil
        }
        location = try? c.decodeIfPresent(String.self, forKey: .location)
    }

    public init(name: String? = nil, roomId: String? = nil, location: String? = nil) {
        self.name = name
        self.roomId = roomId
        self.location = location
    }

    public var displayLocation: String {
        if let loc = location, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return loc.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "Аудитория уточняется"
    }

    public var displayName: String {
        if let n = name, !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return n.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "Преподаватель не указан"
    }
}

public struct ScheduleLesson: Identifiable, Codable, Hashable, Sendable {
    public var id: String {
        "\(eventDate)_\(beginTime)_\(subject)_\(instructors.first?.roomId ?? roomId ?? "")_\(eventType)"
    }
    public let beginTime: String
    public let endTime: String
    public let subject: String
    public let eventType: String
    public let eventDate: String
    public let instructors: [ScheduleInstructor]
    // В расписании преподавателя и аудитории этих полей внутри instructors нет:
    // место и группы лежат на верхнем уровне урока (у группы — null).
    public let roomId: String?
    public let location: String?
    public let groups: [String]?
    public let isAllowedToOpen: Bool?
    public var matchedSubjectId: String?

    enum CodingKeys: String, CodingKey {
        case beginTime, endTime, subject, eventType, eventDate, instructors
        case roomId, location, groups, isAllowedToOpen, matchedSubjectId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Защитное декодирование: форма ответа зависит от типа расписания
        // (группа / преподаватель / аудитория), отсутствующие поля — по умолчанию.
        beginTime = (try? c.decodeIfPresent(String.self, forKey: .beginTime)) ?? ""
        endTime = (try? c.decodeIfPresent(String.self, forKey: .endTime)) ?? ""
        subject = (try? c.decodeIfPresent(String.self, forKey: .subject)) ?? ""
        eventType = (try? c.decodeIfPresent(String.self, forKey: .eventType)) ?? ""
        eventDate = (try? c.decodeIfPresent(String.self, forKey: .eventDate)) ?? ""
        instructors = (try? c.decodeIfPresent([ScheduleInstructor].self, forKey: .instructors)) ?? []
        roomId = try? c.decodeIfPresent(String.self, forKey: .roomId)
        location = try? c.decodeIfPresent(String.self, forKey: .location)
        groups = try? c.decodeIfPresent([String].self, forKey: .groups)
        isAllowedToOpen = try? c.decodeIfPresent(Bool.self, forKey: .isAllowedToOpen)
        matchedSubjectId = try? c.decodeIfPresent(String.self, forKey: .matchedSubjectId)
    }

    public init(
        beginTime: String,
        endTime: String,
        subject: String,
        eventType: String,
        eventDate: String,
        instructors: [ScheduleInstructor] = [],
        roomId: String? = nil,
        location: String? = nil,
        groups: [String]? = nil,
        isAllowedToOpen: Bool? = nil,
        matchedSubjectId: String? = nil
    ) {
        self.beginTime = beginTime
        self.endTime = endTime
        self.subject = subject
        self.eventType = eventType
        self.eventDate = eventDate
        self.instructors = instructors
        self.roomId = roomId
        self.location = location
        self.groups = groups
        self.isAllowedToOpen = isAllowedToOpen
        self.matchedSubjectId = matchedSubjectId
    }

    /// Место проведения: в расписании группы — из карточки преподавателя,
    /// в расписании преподавателя и аудитории — на верхнем уровне урока.
    public var displayLocation: String {
        if let loc = location, !loc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return loc.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return instructors.first?.displayLocation ?? "Аудитория уточняется"
    }

    /// Строка «кто»: преподаватели (расписание группы) или группы,
    /// у которых проходит занятие (расписание преподавателя и аудитории).
    public var peopleLine: String {
        if !instructors.isEmpty {
            let names = instructors.map { $0.displayName }
            return names.joined(separator: ", ")
        }
        if let groups, !groups.isEmpty {
            return groups.joined(separator: ", ")
        }
        return ""
    }

    public var formattedTimeRange: String {
        let b = String(beginTime.prefix(5))
        let e = String(endTime.prefix(5))
        return "\(b) — \(e)"
    }

    public var eventTypeIcon: String {
        let lower = eventType.lowercased()
        if lower.contains("лекц") {
            return "book.fill"
        } else if lower.contains("практ") {
            return "pencil.and.ruler.fill"
        } else if lower.contains("лабор") {
            return "flask.fill"
        } else if lower.contains("консуль") {
            return "person.2.fill"
        } else if lower.contains("экзам") || lower.contains("зачет") || lower.contains("зачёт") {
            return "checkmark.seal.fill"
        }
        return "calendar"
    }
}
