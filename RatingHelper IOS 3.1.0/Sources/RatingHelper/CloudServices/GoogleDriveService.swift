import Foundation
import CryptoKit

public struct GoogleDriveUploadResponse: Codable, Sendable {
    public let success: Bool
    public let downloadUrl: String?
    public let fileId: String?
    public let fileSizeBytes: Int64?
    public let fileSha256: String?
    public let error: String?
}

public struct GoogleDriveUploadResult: Sendable {
    public let fileId: String?
    public let downloadUrl: String
    public let fileSizeBytes: Int64
    public let fileSha256: String
    public var fileUrl: String { downloadUrl }
}

public actor GoogleDriveService {
    public static let shared = GoogleDriveService()

    private let supabase = SupabaseService.shared
    private let client = HTTPClient.shared
    private var cachedScriptUrl: String?

    private init() {}

    private func getScriptUrl() async -> String? {
        if let cached = cachedScriptUrl, !cached.isEmpty {
            return cached
        }
        let url = await supabase.getConfig(key: "google_drive_script_url")
        self.cachedScriptUrl = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        return cachedScriptUrl
    }

    public func upload(
        data: Data,
        fileName: String,
        mimeType: String,
        subjectId: String,
        checkpointId: String
    ) async throws -> String {
        let res = try await uploadFile(data: data, fileName: fileName, mimeType: mimeType, subjectId: subjectId, checkpointId: checkpointId)
        return res.downloadUrl
    }

    /// Ключи кэша ссылок в UserDefaults (префикс drive_upload_). Аудит 4.1: без ограничения
    /// кэш рос бесконечно. При превышении лимита удаляются только самые старые записи
    /// (по времени сохранения), только что записанный ключ сохраняется гарантированно.
    private static let driveCachePrefix = "drive_upload_"
    private static let driveCacheLimit = 200

    private func pruneDriveCache(keeping newestKey: String? = nil) {
        let defaults = UserDefaults.standard
        let dict = defaults.dictionaryRepresentation()
        let entries: [(key: String, date: Date)] = dict.compactMap { key, value in
            guard key.hasPrefix(Self.driveCachePrefix), let url = value as? String, !url.isEmpty else { return nil }
            // Время создания записи кодируем в отдельном ключе-метке; если метки нет — считаем старой.
            if let ts = defaults.object(forKey: "meta_\(key)") as? TimeInterval {
                return (key, Date(timeIntervalSince1970: ts))
            }
            return (key, .distantPast)
        }
        guard entries.count > Self.driveCacheLimit else { return }
        let sorted = entries.sorted { $0.date > $1.date }
        for stale in sorted.dropFirst(Self.driveCacheLimit) where stale.key != newestKey {
            defaults.removeObject(forKey: stale.key)
            defaults.removeObject(forKey: "meta_\(stale.key)")
        }
    }

    public func uploadFile(
        data: Data,
        fileName: String,
        mimeType: String,
        subjectId: String,
        checkpointId: String
    ) async throws -> GoogleDriveUploadResult {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let cacheKey = "drive_upload_\(subjectId)_\(checkpointId)_\(digest)"
        if let cached = UserDefaults.standard.string(forKey: cacheKey), !cached.isEmpty {
            return GoogleDriveUploadResult(
                fileId: nil,
                downloadUrl: cached,
                fileSizeBytes: Int64(data.count),
                fileSha256: digest
            )
        }
        let gasUrlStr = await getScriptUrl()

        // 1. Try Google Apps Script / Google Drive
        if let gasUrlStr = gasUrlStr, let gasUrl = URL(string: gasUrlStr) {
            let base64 = data.base64EncodedString()
            let payload: [String: Any] = [
                "action": "uploadMaterial",
                "fileName": fileName,
                "fileData": base64,
                "mimeType": mimeType
            ]

            if let bodyData = try? JSONSerialization.data(withJSONObject: payload) {
                do {
                    let resp: GoogleDriveUploadResponse = try await client.requestJSON(
                        url: gasUrl,
                        method: "POST",
                        headers: ["Content-Type": "text/plain"],
                        body: bodyData,
                        timeoutInterval: 90
                    )
                    if resp.success, let dl = resp.downloadUrl, !dl.isEmpty {
                        UserDefaults.standard.set(dl, forKey: cacheKey)
                        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "meta_\(cacheKey)")
                        pruneDriveCache(keeping: cacheKey)
                        return GoogleDriveUploadResult(
                            fileId: resp.fileId,
                            downloadUrl: dl,
                            fileSizeBytes: resp.fileSizeBytes ?? Int64(data.count),
                            fileSha256: resp.fileSha256 ?? digest
                        )
                    }
                } catch {
                    print("Google Drive upload failed, falling back to Supabase Storage: \(error)")
                }
            }
        }

        // 2. Fallback: Supabase Storage
        let sanitized = fileName.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
        let storagePath = "\(subjectId)/\(checkpointId)/\(Int64(Date().timeIntervalSince1970))_\(sanitized)"
        let storageUrlStr = "\(APIEndpoints.supabaseURL)/storage/v1/object/materials/\(storagePath)"

        guard let storageUrl = URL(string: storageUrlStr) else {
            throw NetworkError.invalidURL(storageUrlStr)
        }

        let headers = [
            "apikey": APIEndpoints.supabaseKey,
            "Authorization": "Bearer \(APIEndpoints.supabaseKey)",
            "Content-Type": mimeType
        ]

        let (_, httpResp) = try await client.request(
            url: storageUrl,
            method: "POST",
            headers: headers,
            body: data
        )

        guard httpResp.statusCode >= 200 && httpResp.statusCode < 300 else {
            throw NetworkError.serverError(httpResp.statusCode, "Не удалось загрузить файл в хранилище Supabase")
        }

        let publicURL = "\(APIEndpoints.supabaseURL)/storage/v1/object/public/materials/\(storagePath)"
        UserDefaults.standard.set(publicURL, forKey: cacheKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "meta_\(cacheKey)")
        pruneDriveCache(keeping: cacheKey)
        return GoogleDriveUploadResult(
            fileId: nil,
            downloadUrl: publicURL,
            fileSizeBytes: Int64(data.count),
            fileSha256: digest
        )
    }

    /// Удаление файла с Google Диска при сбое сохранения в БД (защита от сиротских файлов)
    public func deleteFile(fileId: String) async {
        guard !fileId.isEmpty, let gasUrlStr = await getScriptUrl(), let gasUrl = URL(string: gasUrlStr) else {
            return
        }
        let payload: [String: Any] = [
            "action": "deleteFile",
            "fileId": fileId
        ]
        if let bodyData = try? JSONSerialization.data(withJSONObject: payload) {
            _ = try? await client.request(url: gasUrl, method: "POST", headers: ["Content-Type": "text/plain"], body: bodyData)
        }
    }
}
