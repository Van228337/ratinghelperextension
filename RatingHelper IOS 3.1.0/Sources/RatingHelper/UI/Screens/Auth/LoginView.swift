import SwiftUI

public struct LoginView: View {
    @EnvironmentObject private var appState: AppState
    @State private var loginText: String = ""
    @State private var passwordText: String = ""
    @State private var rememberMe: Bool = true
    @State private var alsoLoginMoodle: Bool = false
    @State private var isPasswordVisible: Bool = false

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    // Header logo & branding
                    VStack(spacing: 12) {
                        Image(systemName: "graduationcap.circle.fill")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 76, height: 76)
                            .foregroundColor(AppTheme.susuBluePrimary)

                        Text("Rating Helper")
                            .font(.title.weight(.bold))

                        Text("Калькулятор БРС и рейтинг ЮУрГУ")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 40)

                    // Form Fields
                    VStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Логин в Универис / SUSU")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            HStack {
                                Image(systemName: "person.fill")
                                    .foregroundColor(.secondary)
                                    .frame(width: 20)
                                TextField("логин (например, ivanovii)", text: $loginText)
                                    .textContentType(.username)
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(12)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Пароль")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            HStack {
                                Image(systemName: "lock.fill")
                                    .foregroundColor(.secondary)
                                    .frame(width: 20)
                                if isPasswordVisible {
                                    TextField("пароль", text: $passwordText)
                                        .textContentType(.password)
                                        .autocapitalization(.none)
                                        .disableAutocorrection(true)
                                } else {
                                    SecureField("пароль", text: $passwordText)
                                        .textContentType(.password)
                                        .autocapitalization(.none)
                                        .disableAutocorrection(true)
                                }
                                Button {
                                    isPasswordVisible.toggle()
                                } label: {
                                    Image(systemName: isPasswordVisible ? "eye.slash.fill" : "eye.fill")
                                        .foregroundColor(.secondary)
                                }
                                .accessibilityLabel(isPasswordVisible ? "Скрыть пароль" : "Показать пароль")
                            }
                            .padding(12)
                            .background(Color(.secondarySystemBackground))
                            .cornerRadius(12)
                        }

                        Toggle(isOn: $rememberMe) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Запомнить меня")
                                    .font(.subheadline.weight(.medium))
                                Text("Безопасное сохранение сессии в Keychain")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.top, 4)

                        Toggle(isOn: $alsoLoginMoodle) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Также войти в Moodle")
                                    .font(.subheadline.weight(.medium))
                                Text("Подключение к Электронному ЮУрГУ (edu.susu.ru) с этими же учётными данными")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal)

                    if let err = appState.errorMessage {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(AppTheme.dangerRed)
                            Text(err)
                                .font(.footnote)
                                .foregroundColor(AppTheme.dangerRed)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.dangerRed.opacity(0.1))
                        .cornerRadius(12)
                        .padding(.horizontal)
                    }

                    // Login Button
                    Button {
                        Task {
                            _ = await appState.login(
                                loginText: loginText.trimmingCharacters(in: .whitespacesAndNewlines),
                                passwordText: passwordText,
                                rememberMe: rememberMe,
                                alsoLoginMoodle: alsoLoginMoodle
                            )
                        }
                    } label: {
                        HStack {
                            if appState.isLoading {
                                ProgressView()
                                    .tint(.white)
                                    .padding(.trailing, 6)
                            }
                            Text(appState.isLoading ? "Вход..." : "Войти в систему")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(loginText.isEmpty || passwordText.isEmpty ? Color(uiColor: .systemGray3) : AppTheme.susuBluePrimary)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    .disabled(loginText.isEmpty || passwordText.isEmpty || appState.isLoading)
                    .padding(.horizontal)

                    // Legal consent note
                    legalConsentNote
                        .padding(.horizontal, 24)

                    // Privacy notice
                    VStack(spacing: 6) {
                        Text("Защита и конфиденциальность")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Text(alsoLoginMoodle
                             ? "Пароли передаются только на официальные серверы ЮУрГУ (online.susu.ru и edu.susu.ru) по защищённому HTTPS-соединению. Токен Moodle хранится в Keychain устройства."
                             : "Пароли отправляются исключительно на официальный сервер университета online.susu.ru через защищённое HTTPS-соединение.")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .padding(.top, 10)
                }
            }
        }
    }

    /// Строка согласия под кнопкой входа со ссылками на опубликованные документы.
    private var legalConsentNote: some View {
        var text = AttributedString("Нажимая «Войти в систему», вы принимаете ")
        text += documentLink("Пользовательское соглашение", .userAgreement)
        text += AttributedString(" и ")
        text += documentLink("Политику конфиденциальности", .privacyPolicy)
        text += AttributedString(", а также даёте ")
        text += documentLink("согласие на обработку персональных данных", .personalDataConsent)
        text += AttributedString(".")

        return Text(text)
            .font(.caption2)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
    }

    private func documentLink(_ title: String, _ document: LegalDocuments.Document) -> AttributedString {
        var link = AttributedString(title)
        link.link = document.url
        link.foregroundColor = .blue
        return link
    }
}
