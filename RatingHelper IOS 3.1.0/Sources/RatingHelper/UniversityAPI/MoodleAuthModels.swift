import Foundation

// MARK: - Модели ответов Moodle

/// Ответ `POST https://edu.susu.ru/login/token.php?lang=ru`.
///
/// Успех: `token` (основной токен Web Services) и `privatetoken`. Для обычных
/// REST-запросов `privatetoken` не требуется: он разбирается в модель, но не
/// используется и не сохраняется.
/// Неудача: Moodle возвращает HTTP 200 с телом `{"error": ..., "errorcode": ...}`
/// вместо токена, поэтому решение принимается по содержимому, а не по статусу.
public struct MoodleTokenResponse: Codable, Sendable, Equatable {
    public let token: String?
    public let privatetoken: String?
    public let error: String?
    public let errorcode: String?

    /// Валидирует ответ и возвращает основной токен или типизированную ошибку.
    /// Код ошибки (`errorcode`) анализируется первым: он машинный и стабильный,
    /// в отличие от локализованного текста `error`.
    public func validatedToken() throws -> String {
        if let errorcode = errorcode, !errorcode.isEmpty {
            if errorcode == "invalidlogin" {
                throw MoodleAuthError.invalidCredentials
            }
            throw MoodleAuthError.tokenRequestFailed(errorcode)
        }
        if error != nil {
            // Часть сборок Moodle отдаёт error без errorcode.
            throw MoodleAuthError.tokenRequestFailed(nil)
        }
        guard let token, !token.isEmpty else {
            throw MoodleAuthError.badResponse("в ответе нет токена")
        }
        return token
    }
}

/// Ответ `core_webservice_get_site_info` (`POST .../webservice/rest/server.php`).
/// Успех: `sitename`, `username`, `fullname`, `userid`, `release`.
/// Ошибка (тоже при HTTP 200): `exception`, `errorcode`, `message`.
public struct MoodleSiteInfo: Codable, Sendable, Equatable {
    public let sitename: String?
    public let username: String?
    public let fullname: String?
    public let userid: Int?
    public let release: String?
    public let exception: String?
    public let errorcode: String?
    public let message: String?

    /// nil, если ответ корректен и пользователь определён (токен проверен).
    /// Иначе типизированная проблема: недействительный токен или сбой проверки.
    public func validationProblem() -> MoodleAuthError? {
        if let errorcode = errorcode, !errorcode.isEmpty {
            if errorcode == "invalidtoken" {
                return .invalidToken
            }
            return .verificationFailed(errorcode)
        }
        if exception != nil {
            return .verificationFailed(nil)
        }
        guard let username, !username.isEmpty else {
            // Ответ без пользователя не подтверждает валидность токена.
            return .verificationFailed(nil)
        }
        return nil
    }
}

/// Результат успешной авторизации Moodle: проверенный токен и данные
/// `site_info` из ответа проверки. Сервис сохраняет из этого только токен.
public struct MoodleAccountInfo: Sendable, Equatable {
    public let token: String
    public let userId: Int?
    public let username: String
    public let fullName: String?
    public let siteName: String?
}

// MARK: - Ошибки

/// Ошибки Keychain-хранилища токена Moodle. Несут исходный статус
/// Security.framework, чтобы вызывающий код мог отличать ситуации.
public enum MoodleTokenStorageError: Error, Equatable, Sendable {
    /// Запись не удалось создать или обновить (SecItemAdd/SecItemUpdate).
    case saveFailed(OSStatus)
    /// Токен не удалось прочитать: ошибка доступа к Keychain (SecItemCopyMatching).
    case accessFailed(OSStatus)
    /// Запись не удалось удалить (SecItemDelete).
    case deleteFailed(OSStatus)
}

/// Типизированные ошибки дополнительной авторизации Moodle (edu.susu.ru).
/// Независимы от ошибок основной авторизации Rating Helper. Тексты понятны
/// пользователю: сырые технические ответы Moodle наружу не отдаются.
public enum MoodleAuthError: Error, LocalizedError, Equatable, Sendable {
    /// Пустой логин или пароль.
    case missingCredentials
    /// `login/token.php` вернул errorcode=invalidlogin: неверный логин или пароль.
    case invalidCredentials
    /// Токен не выдан: token.php вернул другую ошибку (код для диагностики).
    case tokenRequestFailed(String?)
    /// Токен получен, но отклонён `core_webservice_get_site_info` (invalidtoken).
    case invalidToken
    /// Проверку токена завершить не удалось (другая ошибка site_info).
    case verificationFailed(String?)
    /// Сетевая ошибка (код URLError для диагностики).
    case networkFailure(URLError.Code)
    /// Превышено время ожидания ответа.
    case timeout
    /// Ответ не удалось разобрать (не JSON, неожиданный HTTP-статус).
    case badResponse(String)
    /// Ошибка Keychain при сохранении, чтении или удалении токена.
    case keychainFailure(MoodleTokenStorageError)
    /// Неизвестная ошибка Moodle.
    case unknown(String?)

    public var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Не указаны логин или пароль для входа в Moodle."
        case .invalidCredentials:
            return "Неверный логин или пароль для Moodle (edu.susu.ru)."
        case .tokenRequestFailed:
            return "Moodle не выдал токен. Попробуйте войти позже."
        case .invalidToken:
            return "Подключение к Moodle отклонено: требуется повторный вход."
        case .verificationFailed:
            return "Не удалось проверить подключение к Moodle. Попробуйте позже."
        case .networkFailure:
            return "Нет связи с сервером Moodle (edu.susu.ru). Проверьте подключение к интернету."
        case .timeout:
            return "Превышено время ожидания ответа Moodle (edu.susu.ru)."
        case .badResponse:
            return "Сервер Moodle вернул неожиданный ответ. Попробуйте позже."
        case .keychainFailure:
            return "Не удалось безопасно сохранить токен Moodle на устройстве."
        case .unknown:
            return "Неизвестная ошибка Moodle. Попробуйте позже."
        }
    }
}

// MARK: - Кодирование формы

/// Кодирование тела `application/x-www-form-urlencoded` через URLComponents:
/// каждое значение экранируется целиком, «сырая» конкатенация строк не
/// используется, спецсимволы пароля («+», «&», «=») не искажаются.
enum FormURLEncoding {
    static func encode(_ fields: [(String, String)]) -> Data? {
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        // URLComponents оставляет «+» в query как есть, а форма трактует его
        // как пробел: принудительно кодируем «+» в «%2B».
        let query = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return query?.data(using: .utf8)
    }
}
