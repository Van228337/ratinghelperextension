import Foundation

public enum APIEndpoints {
    public static let susuBase = "https://online.susu.ru"
    public static let loginPage = "https://online.susu.ru/login"
    public static let loginAPI = "https://online.susu.ru/microgateway/api/auth/login"
    public static let updateTokenAPI = "https://online.susu.ru/microgateway/api/auth/UpdateToken"

    public static func subjects(term: Int) -> String {
        "https://online.susu.ru/microgateway/api/StudyActivity/Subjects/\(term)/ru"
    }

    public static func journal(disciplineId: String, term: Int, isCourseWork: Bool = false) -> String {
        "https://online.susu.ru/microgateway/api/StudyActivity/Journal/\(disciplineId)/\(term)/IsCourseWorkOrProject/\(isCourseWork ? "true" : "false")/ru"
    }

    public static func groupSchedule(groupId: String) -> String {
        "https://online.susu.ru/microgateway/api/Schedule/GetGroupSchedule/\(groupId)"
    }

    /// Расписание преподавателя (результат поиска с isLecturer = true).
    public static func instructorSchedule(id: String) -> String {
        "https://online.susu.ru/microgateway/api/Schedule/GetInstructorSchedule/\(id)"
    }

    /// Расписание аудитории (результат поиска с isRoom = true).
    public static func roomSchedule(id: String) -> String {
        "https://online.susu.ru/microgateway/api/Schedule/GetRoomSchedule/\(id)"
    }

    /// Поиск расписаний по строке: группа, преподаватель или аудитория.
    /// Endpoint принимает только POST с JSON-телом {"searchValue": "..."}
    /// (GET отдаёт 405, метод подтверждён по CORS preflight: allow-methods: POST).
    public static let scheduleSearch = "https://online.susu.ru/microgateway/api/Schedule/SearchSchedules"

    public static let supabaseURL = "https://ysrkzvqzlvpoeyxmywdd.supabase.co"
    public static let supabaseKey = "sb_publishable_zmYaWaMZW0hEkDeb9R_N8Q_BPJXNG_F"

    /// Moodle ЮУрГУ (Электронный ЮУрГУ): опциональная дополнительная авторизация.
    /// Токен `moodle_mobile_app` живёт только в Keychain устройства и никуда,
    /// кроме edu.susu.ru, не передаётся (см. MOODLE_RESEARCH.md).
    public static let moodleBase = "https://edu.susu.ru"
    public static let moodleTokenAPI = "https://edu.susu.ru/login/token.php?lang=ru"
    public static let moodleRestAPI = "https://edu.susu.ru/webservice/rest/server.php"

    // Public endpoint of the deployed Google Apps Script gateway. The value
    // from app_config remains preferred; this fallback keeps moderation
    // available if a device cannot read app_config during a transient outage.
    public static let googleAppsScriptGateway = "https://script.google.com/macros/s/AKfycbwYhcWQFDtdDxRF_E8JEh9GZOT7Ps-uvoYKyWxNWTUhv9qMoLzxgSyIUvVORM8FLGSWCg/exec"
}
