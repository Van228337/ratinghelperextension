import Foundation

public actor SusuScheduleService {
    public static let shared = SusuScheduleService()

    private let auth = SusuAuthService.shared
    private let client = HTTPClient.shared
    private let store = LocalStore.shared
    private var lastFetchTimes: [String: Date] = [:]

    private init() {}

    public static var susuCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Yekaterinburg") ?? TimeZone(secondsFromGMT: 5 * 3600)!
        cal.locale = Locale(identifier: "ru_RU")
        return cal
    }

    // Аудит 3.3: переиспользуемые форматтеры (раньше создавались на каждый вызов).
    // Форматы/таймзоны прежние: "yyyy-MM-dd", Asia/Yekaterinburg.
    private static let apiDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Yekaterinburg") ?? TimeZone(secondsFromGMT: 5 * 3600)!
        f.locale = Locale(identifier: "ru_RU")
        return f
    }()

    private static let apiDateFormatterNoLocale: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Yekaterinburg") ?? TimeZone(secondsFromGMT: 5 * 3600)!
        return f
    }()

    public static func todayDateString() -> String {
        apiDateFormatter.string(from: Date())
    }

    public static func formatDateString(_ date: Date) -> String {
        apiDateFormatterNoLocale.string(from: date)
    }

    public func fetchSchedule(
        targetId: String,
        kind: ScheduleTargetKind = .group,
        forceRefresh: Bool = false
    ) async throws -> [ScheduleLesson] {
        let cleanGroupId = targetId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanGroupId.isEmpty else {
            throw NetworkError.invalidURL("Не указан идентификатор расписания.")
        }

        if !forceRefresh,
           let lastFetch = lastFetchTimes[cleanGroupId],
           Date().timeIntervalSince(lastFetch) < 1800,
           let cached = await store.loadSchedule(groupId: cleanGroupId), !cached.isEmpty {
            return cached
        }

        // Endpoint зависит от типа расписания — как на сайте:
        // isLecturer -> GetInstructorSchedule, isRoom -> GetRoomSchedule, иначе GetGroupSchedule.
        let urlString: String
        switch kind {
        case .group:
            urlString = APIEndpoints.groupSchedule(groupId: cleanGroupId)
        case .instructor:
            urlString = APIEndpoints.instructorSchedule(id: cleanGroupId)
        case .room:
            urlString = APIEndpoints.roomSchedule(id: cleanGroupId)
        }
        guard let url = URL(string: urlString) else {
            throw NetworkError.invalidURL(urlString)
        }

        let headers = [
            "Accept": "application/json, text/plain, */*",
            "Origin": APIEndpoints.susuBase
        ]

        do {
            let lessons: [ScheduleLesson] = try await auth.performAuthorizedRequest(url: url, headers: headers)
            lastFetchTimes[cleanGroupId] = Date()
            await store.saveSchedule(groupId: cleanGroupId, lessons: lessons)
            return lessons
        } catch {
            if let offlineCached = await store.loadSchedule(groupId: cleanGroupId), !offlineCached.isEmpty {
                return offlineCached
            }
            throw error
        }
    }

    public func searchSchedules(searchValue: String) async throws -> [ScheduleSearchResult] {
        let query = searchValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        guard let url = URL(string: APIEndpoints.scheduleSearch) else {
            throw NetworkError.invalidURL(APIEndpoints.scheduleSearch)
        }

        // Сайт шлёт этот POST строго как form-urlencoded: перехватчик axios
        // (appShellAxios) перезаписывает Content-Type на x-www-form-urlencoded
        // для каждого запроса, и {searchValue: ...} сериализуется в тело формы.
        // С JSON-телом эндпоинт отвечает 200 с пустым списком.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query

        // Основная попытка — форма, как на сайте; запасная — JSON (на случай
        // изменения API). Берём первый непустой результат.
        var lastError: Error?
        for format in ScheduleSearchBodyFormat.allCases {
            // Стирание символов отменяет задачу — не начинать следующую попытку.
            try Task.checkCancellation()
            do {
                let body = try format.body(query: query, encoded: encoded)
                let data = try await auth.performAuthorizedData(
                    url: url,
                    method: "POST",
                    headers: format.headers,
                    body: body
                )
                let found = try Self.parseSearchResults(from: data)
                if !found.isEmpty {
                    return found
                }
            } catch {
                lastError = error
            }
        }

        if let lastError {
            throw lastError
        }
        return []
    }

    /// Формат тела поиска: form — как на сайте, json — запасной.
    private enum ScheduleSearchBodyFormat: CaseIterable {
        case form
        case json

        var headers: [String: String] {
            switch self {
            case .form:
                return [
                    "Accept": "application/json, text/plain, */*",
                    "Content-Type": "application/x-www-form-urlencoded"
                ]
            case .json:
                return [
                    "Accept": "application/json, text/plain, */*",
                    "Content-Type": "application/json"
                ]
            }
        }

        func body(query: String, encoded: String) throws -> Data {
            switch self {
            case .form:
                return Data("searchValue=\(encoded)".utf8)
            case .json:
                return try JSONEncoder().encode(SearchRequestPayload(searchValue: query))
            }
        }
    }

    private struct SearchRequestPayload: Encodable {
        let searchValue: String
    }

    // MARK: - Разбор ответа поиска

    private static func parseSearchResults(from data: Data) throws -> [ScheduleSearchResult] {
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            let preview = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw NetworkError.decodingError("Не удалось разобрать ответ поиска. \(preview)")
        }

        guard let items = findFirstListOfObjects(in: root, depth: 0) else { return [] }

        return items.compactMap { item in
            let id = stringField(item, keys: ["id"]) ?? ""
            guard !id.isEmpty else { return nil }
            return ScheduleSearchResult(
                id: id,
                fullName: stringField(item, keys: ["fullName"]) ?? "",
                shortName: stringField(item, keys: ["shortName"]) ?? "",
                description: stringField(item, keys: ["description"]),
                shortDescription: stringField(item, keys: ["shortDescription"]),
                isLecturer: boolField(item, keys: ["isLecturer"]),
                isRoom: boolField(item, keys: ["isRoom"])
            )
        }
    }

    /// Рекурсивно ищет первый непустой массив словарей (до 4 уровней вложенности).
    private static func findFirstListOfObjects(in value: Any, depth: Int) -> [[String: Any]]? {
        guard depth < 4 else { return nil }
        if let array = value as? [Any] {
            let dicts = array.compactMap { $0 as? [String: Any] }
            return dicts.isEmpty ? nil : dicts
        }
        guard let dict = value as? [String: Any] else { return nil }
        // Сначала типовые ключи обёрток, затем остальные по порядку.
        let preferred = ["schedules", "items", "data", "list", "result", "values", "$values"]
        var checked = Set<String>()
        for key in preferred {
            guard let nested = dict[key] else { continue }
            checked.insert(key)
            if let found = findFirstListOfObjects(in: nested, depth: depth + 1) {
                return found
            }
        }
        for (key, nested) in dict where !checked.contains(key) {
            if let found = findFirstListOfObjects(in: nested, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private static func stringField(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = dict[key] as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            } else if let n = dict[key] as? NSNumber {
                return n.stringValue
            }
        }
        return nil
    }

    private static func boolField(_ dict: [String: Any], keys: [String]) -> Bool {
        for key in keys {
            if let n = dict[key] as? NSNumber { return n.boolValue }
            if let b = dict[key] as? Bool { return b }
        }
        return false
    }

    public static func matchLessons(lessons: [ScheduleLesson], with subjects: [Subject]) -> [ScheduleLesson] {
        guard !subjects.isEmpty else { return lessons }
        var result = lessons
        for i in 0..<result.count {
            let lessonSubjectClean = normalize(result[i].subject)
            if let matched = subjects.first(where: {
                let subNameClean = normalize($0.disciplineName)
                return subNameClean == lessonSubjectClean ||
                       subNameClean.contains(lessonSubjectClean) ||
                       lessonSubjectClean.contains(subNameClean)
            }) {
                result[i].matchedSubjectId = matched.disciplineId
            }
        }
        return result
    }

    private static func normalize(_ str: String) -> String {
        str.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
