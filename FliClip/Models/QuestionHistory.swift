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

    init(source: VideoSource) {
        switch source {
        case let .youtube(id, title):
            self = .youtube(id: id, title: title)
        case let .photos(localIdentifier, title):
            self = .photos(localIdentifier: localIdentifier, title: title)
        case let .file(url, title):
            self = .file(urlString: url.absoluteString, title: title)
        }
    }

    var title: String {
        switch self {
        case let .youtube(_, title), let .photos(_, title), let .file(_, title):
            return title
        }
    }

    var videoSource: VideoSource {
        switch self {
        case let .youtube(id, title):
            return .youtube(id: id, title: title)
        case let .photos(localIdentifier, title):
            return .photos(localIdentifier: localIdentifier, title: title)
        case let .file(urlString, title):
            return .file(url: URL(string: urlString) ?? URL(fileURLWithPath: urlString), title: title)
        }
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
        case .photos:
            return nil
        }
    }
}

@MainActor
final class QuestionHistoryStore: ObservableObject {
    @Published private(set) var sessions: [QuestionHistorySession] = []

    private let storageKey = "st.rio.fliclip.questionHistorySessions"
    private let maxSessionCount = 40

    init() {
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
                source: HistoryVideoSource(source: source),
                playedAt: now
            )
        }

        let session = QuestionHistorySession(id: UUID(), playedAt: now, entries: entries)
        sessions.insert(session, at: 0)
        if sessions.count > maxSessionCount {
            sessions = Array(sessions.prefix(maxSessionCount))
        }
        save()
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
        UserDefaults.standard.removeObject(forKey: storageKey)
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
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([QuestionHistorySession].self, from: data) else {
            return
        }
        sessions = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(sessions) else {
            return
        }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}
