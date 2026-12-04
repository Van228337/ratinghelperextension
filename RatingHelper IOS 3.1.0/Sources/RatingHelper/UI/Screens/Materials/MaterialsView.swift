import SwiftUI
import QuickLook

public struct ActivityView: UIViewControllerRepresentable {
    public let activityItems: [Any]
    public let applicationActivities: [UIActivity]? = nil

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: applicationActivities)
    }

    public func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

public struct MaterialsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    public let checkpoint: CheckpointItem
    public let subjectId: String
    public let teacherName: String

    @State private var materials: [MaterialItem] = []
    @State private var userVotes: [String: String] = [:]
    @State private var isLoading: Bool = true
    @State private var showingUploadSheet: Bool = false

    // File download & preview
    @State private var downloadingItem: MaterialItem? = nil
    @State private var downloadedLocalURL: URL? = nil
    @State private var showingShareSheet: Bool = false
    @State private var downloadErrorMessage: String? = nil
    // Аудит 4.2: текущая задача скачивания — отменяется при закрытии экрана.
    @State private var downloadTask: Task<Void, Never>? = nil

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Checkpoint Header Card
                    VStack(alignment: .leading, spacing: 6) {
                        Text(checkpoint.title)
                            .font(.headline)
                        HStack {
                            Text("Максимум: \(String(format: "%g", checkpoint.max)) б.")
                                .font(.caption.weight(.medium))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("Материалов: \(materials.count)")
                                .font(.caption.weight(.bold))
                                .foregroundColor(AppTheme.susuBluePrimary)
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)
                    .padding(.horizontal)

                    if let err = downloadErrorMessage {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(AppTheme.dangerRed)
                            Text(err)
                                .font(.caption)
                                .foregroundColor(AppTheme.dangerRed)
                        }
                        .padding(.horizontal)
                    }

                    if let appUser = appState.appUser, !appUser.canViewMaterials {
                        VStack(spacing: 12) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 48))
                                .foregroundColor(AppTheme.warningOrange)
                            Text("Доступ к материалам ограничен")
                                .font(.headline)
                            Text("Возможность просмотра и скачивания материалов для вашей учётной записи отключена администратором системы.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                        }
                        .padding(.vertical, 40)
                    } else if isLoading && materials.isEmpty {
                        ProgressView()
                            .padding(.top, 40)
                    } else if materials.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "folder.badge.questionmark")
                                .font(.system(size: 44))
                                .foregroundColor(.secondary)
                            Text("Материалов пока нет")
                                .font(.headline)
                            Text("К этой работе ещё никто не прикрепил методичку или пример отчёта. Загрузите свою работу первым!")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                        }
                        .padding(.top, 40)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(materials) { item in
                                materialCard(item)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Материалы к работе")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingUploadSheet = true
                    } label: {
                        Label("Загрузить", systemImage: "arrow.up.doc.fill")
                    }
                    .disabled(!appState.canUploadFiles)
                }
            }
            .task {
                await loadMaterials()
            }
            .onDisappear {
                // Аудит 4.2: закрытие экрана отменяет активное скачивание,
                // чтобы соединение не висело и не тратило трафик в фоне.
                downloadTask?.cancel()
                downloadTask = nil
            }
            .sheet(isPresented: $showingUploadSheet) {
                UploadMaterialSheet(
                    checkpoint: checkpoint,
                    subjectId: subjectId,
                    teacherName: teacherName
                ) {
                    // После публикации материала — принудительное обновление (не из кэша).
                    Task { await loadMaterials(forceRefresh: true) }
                }
            }
            .sheet(isPresented: $showingShareSheet) {
                if let url = downloadedLocalURL {
                    ActivityView(activityItems: [url])
                }
            }
        }
    }

    private func loadMaterials(forceRefresh: Bool = false) async {
        guard appState.canViewMaterials else {
            isLoading = false
            self.materials = []
            return
        }
        // Аудит 3.5: SWR — при повторном открытии экрана мгновенно показываем кэш, потом обновляем.
        let cacheKey = "materials_cache_\(checkpoint.id).json"
        if !forceRefresh,
           let cached: [MaterialItem] = await LocalStore.shared.readCustom([MaterialItem].self, from: cacheKey),
           !cached.isEmpty,
           materials.isEmpty {
            materials = cached
            userVotes = await LocalStore.shared.loadMaterialVotes()
            isLoading = false
        }

        isLoading = materials.isEmpty || forceRefresh
        let list = await SupabaseService.shared.getMaterialsForCheckpoint(
            checkpointId: checkpoint.id,
            userId: appState.effectiveUserId
        )
        // Пустой ответ не затирает уже показанные материалы (защита кэша).
        if !list.isEmpty {
            self.materials = list
            await LocalStore.shared.writeCustom(list, to: cacheKey)
        }
        self.userVotes = await LocalStore.shared.loadMaterialVotes()
        isLoading = false
    }

    private func materialCard(_ item: MaterialItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)

                    HStack(spacing: 6) {
                        Label("\(item.year) г.", systemImage: "calendar")
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        if item.isFresh {
                            Label("Свежая", systemImage: "flame.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(AppTheme.warningOrange)
                        }

                        if let t = item.teacherName, !t.isEmpty {
                            Label(t, systemImage: "person.fill")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Spacer()
            }

            Divider()

            HStack {
                // Open / Download button
                Button {
                    openOrDownload(item)
                } label: {
                    HStack(spacing: 4) {
                        if downloadingItem?.id == item.id {
                            ProgressView()
                                .tint(AppTheme.susuBluePrimary)
                        } else {
                            Image(systemName: "arrow.down.circle.fill")
                        }
                        Text(downloadingItem?.id == item.id ? "Скачивание..." : "Открыть / Скачать")
                            .font(.caption.weight(.bold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.susuBluePrimary)
                .disabled(downloadingItem != nil)

                Spacer()

                // Vote Buttons
                let vote = userVotes[item.id]
                HStack(spacing: 4) {
                    Button {
                        handleVote(item, isUpvote: true)
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.up")
                            Text("\(item.upvotes)")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(vote == "up" ? AppTheme.successGreen : .secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 32)
                        .background(vote == "up" ? AppTheme.successGreen.opacity(0.15) : Color(.tertiarySystemFill))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)

                    Button {
                        handleVote(item, isUpvote: false)
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "arrow.down")
                            Text("\(item.downvotes)")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(vote == "down" ? AppTheme.dangerRed : .secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 32)
                        .background(vote == "down" ? AppTheme.dangerRed.opacity(0.15) : Color(.tertiarySystemFill))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }

    private func handleVote(_ item: MaterialItem, isUpvote: Bool) {
        let prevVote = userVotes[item.id]
        Task {
            do {
                let res = try await SupabaseService.shared.voteMaterial(
                    materialId: item.id,
                    isUpvote: isUpvote,
                    previousVote: prevVote
                )
                if let idx = materials.firstIndex(where: { $0.id == item.id }) {
                    materials[idx].upvotes = res.up
                    materials[idx].downvotes = res.down
                }

                if (isUpvote && prevVote == "up") || (!isUpvote && prevVote == "down") {
                    userVotes.removeValue(forKey: item.id)
                    await LocalStore.shared.saveMaterialVote(materialId: item.id, vote: nil)
                } else {
                    let newVote = isUpvote ? "up" : "down"
                    userVotes[item.id] = newVote
                    await LocalStore.shared.saveMaterialVote(materialId: item.id, vote: newVote)
                }
            } catch {
                print("Vote error: \(error)")
            }
        }
    }

    // MARK: - Кэш скачанных файлов (аудит 3.4)

    /// Каталог кэша: Caches (система может чистить при нехватке места — это допустимо).
    private static var downloadsCacheDirectory: URL {
        let urls = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        let base = urls.first ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("MaterialDownloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Санитизация имени файла — по образцу GoogleDriveService (аудит 3.4).
    private static func sanitizedFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let safe = trimmed.replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
        return safe.isEmpty ? "file" : String(safe.prefix(80))
    }

    /// Если файл уже скачан (по ключу sha256/id), вернуть кэшированную копию.
    private static func cachedDownloadURL(for item: MaterialItem) -> URL? {
        let key = item.fileSha256 ?? item.id
        let ext = (item.fileName as NSString).pathExtension
        let extSuffix = ext.isEmpty ? "" : ".\(ext)"
        let candidate = downloadsCacheDirectory
            .appendingPathComponent("\(sanitizedFileName(key))\(extSuffix)")
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    private func openOrDownload(_ item: MaterialItem) {
        if let appUser = appState.appUser, !appUser.canViewMaterials {
            downloadErrorMessage = "Доступ к материалам ограничен администратором"
            return
        }

        guard let url = URL(string: item.fileUrl) else {
            downloadErrorMessage = "Некорректная ссылка на файл"
            return
        }

        // If it's a web link or drive folder, try downloading or open in Safari
        if !item.fileUrl.hasPrefix("http") {
            downloadErrorMessage = "Неподдерживаемый протокол файла"
            return
        }

        // Аудит 3.4: повторное открытие уже скачанного файла — мгновенно из кэша.
        if let cachedURL = Self.cachedDownloadURL(for: item) {
            self.downloadedLocalURL = cachedURL
            self.showingShareSheet = true
            return
        }

        downloadingItem = item
        downloadErrorMessage = nil

        downloadTask = Task {
            do {
                let (tempURL, _) = try await URLSession.shared.download(from: url)
                // Скачивание могло быть отменено закрытием экрана — не показываем share-sheet.
                guard !Task.isCancelled else { return }
                let ext = url.pathExtension.isEmpty ? "pdf" : url.pathExtension
                let key = item.fileSha256 ?? item.id
                let cacheDir = Self.downloadsCacheDirectory
                // Имя в кэше — по ключу (безопасное), оригинальное имя сохраняем рядом для share-sheet.
                let targetURL = cacheDir
                    .appendingPathComponent(Self.sanitizedFileName(key) + ".\(ext)")

                try? FileManager.default.removeItem(at: targetURL)
                try FileManager.default.moveItem(at: tempURL, to: targetURL)

                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: targetURL)
                    return
                }
                self.downloadedLocalURL = targetURL
                self.downloadingItem = nil
                self.showingShareSheet = true
            } catch let urlError as URLError where urlError.code == .cancelled {
                self.downloadingItem = nil
            } catch is CancellationError {
                self.downloadingItem = nil
            } catch {
                self.downloadingItem = nil
                // Fallback: open via standard openURL
                if UIApplication.shared.canOpenURL(url) {
                    await UIApplication.shared.open(url)
                } else {
                    self.downloadErrorMessage = "Не удалось открыть файл: \(error.localizedDescription)"
                }
            }
        }
    }
}
