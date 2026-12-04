import Foundation

/// Ошибка дополнительной авторизации в Moodle (edu.susu.ru).
/// Полностью независима от основной авторизации Rating Helper.
public enum MoodleAuthError: LocalizedError, Sendable {
    case missingCredentials
    case invalidLogin(String)
    case invalidToken
    case badResponse(String)

    public var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Не указаны логин или пароль для входа в Moodle."
        case .invalidLogin(let message):
            return message
        case .invalidToken:
            return "Полученный токен отклонён сервером Moodle."
        case .badResponse(let detail):
            return "Не удалось обработать ответ Moodle: \(detail)"
        }
    }
}

/// Данные о подключении Moodle, полученные после успешной авторизации.
public struct MoodleAccountInfo: Sendable, Equatable {
    public let token: String
    public let userId: Int?
    public let username: String
    public let fullName: String?
    public let siteName: String?
}

/// Опциональная авторизация в Moodle ЮУрГУ через Web Services (`moodle_mobile_app`).
///
/// Механизм проверен в исследовании (MOODLE_RESEARCH.md):
/// 1. `POST /login/token.php?lang=ru` с `username`, `password`, `service=moodle_mobile_app`.
/// 2. Проверка токена через `core_webservice_get_site_info` (Moodle отвечает
///    HTTP 200 даже на ошибки, поэтому анализируется тело ответа, а не статус).
///
/// Хранение: основной `token` только в iOS Keychain. Пароль после авторизации
/// не сохраняется; `privatetoken` для Web Services не требуется и не хранится.
/// Токен не покидает устройство: не передаётся в Supabase, Apps Script и не попадает в логи.
public actor MoodleAuthService {
    public static let shared = MoodleAuthService()

    private let client = HTTPClient.shared
    private let keychain = KeychainHelper.shared

    /// Ключи Keychain (общий service с остальными ключами приложения).
    private static let tokenKeychainKey = "moodle_ws_token"
    private static let usernameKeychainKey = "moodle_ws_username"

    /// Логин аккаунта последней успешной авторизации Moodle (в памяти процесса).
    public private(set) var connectedUsername: String?
    public private(set) var connectedUserId: Int?

    private init() {}

    // MARK: - Состояние подключения

    /// Есть ли сохранённое подключение к Moodle (токен в Keychain).
    public func hasStoredConnection() -> Bool {
        guard let token = keychain.readString(key: Self.tokenKeychainKey) else { return false }
        return !token.isEmpty
    }

    /// Логин аккаунта Moodle, под которым сохранено подключение.
    public func storedUsername() -> String? {
        guard let username = keychain.readString(key: Self.usernameKeychainKey), !username.isEmpty else {
            return nil
        }
        return username
    }

    /// Полностью удаляет сохранённое подключение к Moodle.
    public func clearConnection() {
        _ = keychain.delete(key: Self.tokenKeychainKey)
        _ = keychain.delete(key: Self.usernameKeychainKey)
        connectedUsername = nil
        connectedUserId = nil
    }

    // MARK: - Авторизация

    /// Дополнительный вход в Moodle теми же учётными данными, что введены на
    /// экране входа Rating Helper. Пароль не сохраняется, логин ошибки не логируется.
    ///
    /// Повторный вход: при любой неудаче прежнее подключение удаляется, чтобы
    /// приложение не считало Moodle подключённой под устаревшим токеном.
    @discardableResult
    public func login(username: String, password: String) async throws -> MoodleAccountInfo {
        do {
            let info = try await performLogin(username: username, password: password)
            return info
        } catch {
            clearConnection()
            throw error
        }
    }

    private func performLogin(username: String, password: String) async throws -> MoodleAccountInfo {
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUsername.isEmpty, !password.isEmpty else {
            throw MoodleAuthError.missingCredentials
        }
        guard let tokenURL = URL(string: APIEndpoints.moodleTokenAPI) else {
            throw NetworkError.invalidURL(APIEndpoints.moodleTokenAPI)
        }
        guard let restURL = URL(string: APIEndpoints.moodleRestAPI) else {
            throw NetworkError.invalidURL(APIEndpoints.moodleRestAPI)
        }

        // Шаг 1. Получение токена. Moodle отвечает HTTP 200 и на успех, и на
        // ошибку (invalidlogin): статус игнорируется, анализируется тело.
        let tokenResponse: MoodleTokenResponse
        do {
            tokenResponse = try await client.requestJSON(
                url: tokenURL,
                method: "POST",
                headers: Self.formHeaders,
                body: Self.formBody([
                    ("username", trimmedUsername),
                    ("password", password),
                    ("service", "moodle_mobile_app")
                ])
            )
        } catch let error as NetworkError {
            if case .decodingError = error {
                throw MoodleAuthError.badResponse("сервер вернул ответ в неожиданном формате")
            }
            throw error
        }

        if let error = tokenResponse.error, !error.isEmpty {
            // Текст ошибки приходит от Moodle уже на русском, например:
            // "Неверный логин или пароль, попробуйте заново."
            throw MoodleAuthError.invalidLogin(error)
        }
        guard let token = tokenResponse.token, !token.isEmpty else {
            throw MoodleAuthError.badResponse("токен не получен")
        }

        // Шаг 2. Обязательная проверка работоспособности токена.
        let siteInfo: MoodleSiteInfo
        do {
            siteInfo = try await client.requestJSON(
                url: restURL,
                method: "POST",
                headers: Self.formHeaders,
                body: Self.formBody([
                    ("wstoken", token),
                    ("wsfunction", "core_webservice_get_site_info"),
                    ("moodlewsrestformat", "json")
                ])
            )
        } catch let error as NetworkError {
            if case .decodingError = error {
                throw MoodleAuthError.badResponse("сервер вернул ответ в неожиданном формате")
            }
            throw error
        }

        // Moodle возвращает HTTP 200 даже при отклонении токена:
        // об ошибке говорят поля exception / errorcode в теле.
        if siteInfo.exception != nil || siteInfo.errorcode != nil {
            throw MoodleAuthError.invalidToken
        }
        guard let infoUsername = siteInfo.username, !infoUsername.isEmpty else {
            throw MoodleAuthError.badResponse("в ответе нет данных пользователя")
        }

        // Шаг 3. Сохранение: только токен и логин (не секрет) в Keychain.
        // Пароль и privatetoken не сохраняются ни в каком виде.
        _ = keychain.saveString(key: Self.tokenKeychainKey, value: token)
        _ = keychain.saveString(key: Self.usernameKeychainKey, value: infoUsername)
        connectedUsername = infoUsername
        connectedUserId = siteInfo.userid

        return MoodleAccountInfo(
            token: token,
            userId: siteInfo.userid,
            username: infoUsername,
            fullName: siteInfo.fullname,
            siteName: siteInfo.sitename
        )
    }

    // MARK: - Формирование запросов

    private static let formHeaders = [
        "Content-Type": "application/x-www-form-urlencoded",
        "Accept": "application/json"
    ]

    /// Тело application/x-www-form-urlencoded. Кодирование только алфавитно-
    /// цифровых символов (как в MoodleCalendarService): спецсимволы пароля
    /// («+», «&», «=») не искажаются при разборе формы на сервере.
    private static func formBody(_ fields: [(String, String)]) -> Data? {
        let encoded = fields
            .map { field -> String in
                let value = field.1.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? field.1
                return "\(field.0)=\(value)"
            }
            .joined(separator: "&")
        return encoded.data(using: .utf8)
    }

    /// Ответ `login/token.php`. При неудаче Moodle возвращает HTTP 200 с телом
    /// {"error": ..., "errorcode": ...} вместо токена.
    private struct MoodleTokenResponse: Decodable {
        let token: String?
        let error: String?
        let errorcode: String?
    }

    /// Ответ `core_webservice_get_site_info`. Успех: sitename, username, userid,
    /// fullname, release. Ошибка: exception / errorcode / message.
    private struct MoodleSiteInfo: Decodable {
        let sitename: String?
        let username: String?
        let fullname: String?
        let userid: Int?
        let release: String?
        let exception: String?
        let errorcode: String?
        let message: String?
    }
}
