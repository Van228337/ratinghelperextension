import Foundation

/// Единый источник версии приложения. Отображается в настройках,
/// отправляется в Supabase (app_users.app_version) и пишется в резервные копии.
public enum AppVersion {
    public static let current = "3.1.0"
}
