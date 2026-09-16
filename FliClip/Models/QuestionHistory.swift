import Foundation

struct QuestionHistorySession: Codable, Identifiable, Hashable {
    let id: UUID
    let playedAt: Date
    let entries: [QuestionHistoryEntry]
}

struct QuestionHistoryEntry: Codable, Identifiable, Hashable {
    let id: UUID
    let source: HistoryVideoSource
    let playedAt: Date

    var title: String {
        source.title
    }

    var videoSource: VideoSource {
        source.videoSource
    }

    var thumbnailURL: URL? {
        source.thumbnailURL
    }

    var shareURLString: String? {
        source.shareURLString
    }
}

enum HistoryVideoSource: Codable, Hashable {
    case youtube(id: String, title: String)
    case photos(localIdentifier: String, title: String)
    case file(urlString: String, title: String)
    case managedFile(fileName: String, title: String)

    init(source: VideoSource, managedDirectory: URL = ManagedVideoLocation.directory) {
        switch source {
        case let .youtube(id, title):
            self = .youtube(id: id, title: title)
        case let .photos(localIdentifier, title):
            self = .photos(localIdentifier: localIdentifier, title: title)
        case let .file(url, title):
            if let name = ManagedVideoLocation.fileName(for: url, directory: managedDirectory) {
                self = .managedFile(fileName: name, title: title)
            } else {
                self = .file(urlString: url.absoluteString, title: title)
            }
        }
    }

    var title: String {
        switch self {
        case let .youtube(_, title), let .photos(_, title), let .file(_, title), let .managedFile(_, title):
            return title
        }
    }

    var videoSource: VideoSource {
        videoSource(in: ManagedVideoLocation.directory)
    }

    func videoSource(in managedDirectory: URL) -> VideoSource {
        switch self {
        case let .youtube(id, title):
            return .youtube(id: id, title: title)
        case let .photos(localIdentifier, title):
            return .photos(localIdentifier: localIdentifier, title: title)
        case let .file(urlString, title):
            return .file(url: URL(string: urlString) ?? URL(fileURLWithPath: urlString), title: title)
        case let .managedFile(fileName, title):
            return .file(url: ManagedVideoLocation.resolve(fileName, directory: managedDirectory), title: title)
        }
    }

    func migratingManagedReference(in managedDirectory: URL) -> HistoryVideoSource {
        guard case let .file(urlString, title) = self,
              let url = URL(string: urlString),
              let name = ManagedVideoLocation.fileName(for: url, directory: managedDirectory)
                ?? ManagedVideoLocation.legacyFileName(for: url) else {
            return self
        }
        return .managedFile(fileName: name, title: title)
    }

    var thumbnailURL: URL? {
        guard case let .youtube(id, _) = self else {
            return nil
        }
        return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
    }

    var shareURLString: String? {
        switch self {
        case let .youtube(id, _):
            return "https://www.youtube.com/watch?v=\(id)"
        case let .file(urlString, _):
            return urlString
        case .photos, .managedFile:
            return nil
        }
    }
}

@MainActor
final class QuestionHistoryStore: ObservableObject {
    @Published private(set) var sessions: [QuestionHistorySession] = []

    private let storageKey = "st.rio.fliclip.questionHistorySessions"
    private let maxSessionCount: Int
    private let defaults: UserDefaults
    private let mediaStore: ManagedVideoStore

    init(
        defaults: UserDefaults = .standard,
        mediaStore: ManagedVideoStore? = nil,
        maxSessionCount: Int = 40
    ) {
        self.defaults = defaults
        self.mediaStore = mediaStore ?? .shared
        self.maxSessionCount = max(1, maxSessionCount)
        load()
    }

    func recordGame(sources: [VideoSource]) -> QuestionHistorySession? {
        let uniqueSources = unique(sources: sources)
        guard !uniqueSources.isEmpty else {
            return nil
        }

        let now = Date()
        let entries = uniqueSources.map { source in
            QuestionHistoryEntry(
                id: UUID(),
                source: HistoryVideoSource(source: source, managedDirectory: mediaStore.directory),
                playedAt: now
            )
        }

        let session = QuestionHistorySession(id: UUID(), playedAt: now, entries: entries)
        sessions.insert(session, at: 0)
        if sessions.count > maxSessionCount {
            sessions = Array(sessions.prefix(maxSessionCount))
        }
        save()
        updateMediaReferences()
        return session
    }

    func entries(page: Int, pageSize: Int) -> [QuestionHistoryEntry] {
        guard pageSize > 0 else {
            return []
        }
        let allEntries = sessions.flatMap(\.entries)
        let start = max(0, page) * pageSize
        guard start < allEntries.count else {
            return []
        }
        let end = min(start + pageSize, allEntries.count)
        return Array(allEntries[start..<end])
    }

    func pageCount(pageSize: Int) -> Int {
        guard pageSize > 0 else {
            return 1
        }
        let count = sessions.flatMap(\.entries).count
        return max(1, Int(ceil(Double(count) / Double(pageSize))))
    }

    func clear() {
        sessions.removeAll()
        defaults.removeObject(forKey: storageKey)
        updateMediaReferences()
        mediaStore.finishRestoringHistory()
    }

    func shareText(for session: QuestionHistorySession?) -> String? {
        guard let session else {
            return nil
        }

        let urls = session.entries.compactMap(\.shareURLString)
        guard !urls.isEmpty else {
            return nil
        }

        return ([AppText.t(ja: "FliClip 出題履歴", en: "FliClip Question History")] + urls)
            .joined(separator: "\n")
    }

    private func unique(sources: [VideoSource]) -> [VideoSource] {
        var seen: Set<String> = []
        return sources.filter { source in
            guard !seen.contains(source.id) else {
                return false
            }
            seen.insert(source.id)
            return true
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey) else {
            updateMediaReferences()
            mediaStore.finishRestoringHistory()
            return
        }
        guard let decoded = try? JSONDecoder().decode([QuestionHistorySession].self, from: data) else {
            return
        }
        sessions = decoded.prefix(maxSessionCount).map { session in
            QuestionHistorySession(
                id: session.id,
                playedAt: session.playedAt,
                entries: session.entries.map { entry in
                    QuestionHistoryEntry(
                        id: entry.id,
                        source: entry.source.migratingManagedReference(in: mediaStore.directory),
                        playedAt: entry.playedAt
                    )
                }
            )
        }
        if sessions != decoded { save() }
        updateMediaReferences()
        mediaStore.finishRestoringHistory()
    }

    private func updateMediaReferences() {
        mediaStore.setReferences(
            owner: "history",
            sources: sessions.flatMap(\.entries).map { $0.source.videoSource(in: mediaStore.directory) }
        )
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(sessions) else {
            return
        }
        defaults.set(data, forKey: storageKey)
    }
}
