import Foundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class VideoLibrary: ObservableObject {
    @Published private(set) var sources: [VideoSource] = []
    @Published var youtubeInput = ""
    @Published private(set) var youtubeState: VideoImportState = .idle
    @Published private(set) var localState: VideoImportState = .idle

    var isImportingYouTube: Bool { youtubeState == .loading }
    var youtubeImportStatus: String? { localizedStatus(youtubeState, isYouTube: true) }
    var localImportStatus: String? { localizedStatus(localState, isYouTube: false) }

    private let mediaStore: ManagedVideoStore
    private let loadYouTube: @MainActor (String) async throws -> [YouTubeCatalogEntry]
    private let selectionOwner = "selection:\(UUID().uuidString)"
    private var generation = UUID()
    private var importTask: Task<Void, Never>?

    init(
        mediaStore: ManagedVideoStore? = nil,
        loadYouTube: @escaping @MainActor (String) async throws -> [YouTubeCatalogEntry] = {
            try await YouTubeCatalogFetcher().videoEntries(from: $0)
        }
    ) {
        self.mediaStore = mediaStore ?? .shared
        self.loadYouTube = loadYouTube
    }

    func invalidateImports(clearSelection: Bool = false) {
        let previousGeneration = generation
        generation = UUID()
        importTask?.cancel()
        importTask = nil
        mediaStore.endImport(previousGeneration)
        youtubeState = .idle
        localState = .idle
        if clearSelection {
            setSources([])
        }
    }

    func addYouTubeEntries(targetPairCount: Int) async {
        let input = youtubeInput.trimmedForFliClip
        guard !input.isEmpty else { return }

        await performImport { token in
            self.youtubeState = .loading
            do {
                let fetcher = YouTubeCatalogFetcher()
                try fetcher.validateInput(input)
                let entries = try await self.loadYouTube(input)
                guard self.isCurrent(token) else { return }
                guard !entries.isEmpty else {
                    self.youtubeState = .empty
                    return
                }
                let replaces = fetcher.shouldReplaceSources(for: input)
                    || self.sources.contains { if case .youtube = $0 { return false }; return true }
                var updatedSources = replaces ? [] : self.sources
                var addedCount = 0
                for entry in entries.shuffled().prefix(max(1, targetPairCount))
                    where !updatedSources.contains(where: { $0.id == "youtube:\(entry.id)" }) {
                    updatedSources.append(.youtube(id: entry.id, title: entry.title))
                    addedCount += 1
                }
                self.setSources(updatedSources)
                self.youtubeState = .completed(total: entries.count, selected: addedCount, replaced: replaces)
                if self.youtubeInput.trimmedForFliClip == input {
                    self.youtubeInput = ""
                }
            } catch {
                guard self.isCurrent(token) else { return }
                let code = (error as? URLError)?.code
                self.youtubeState = [.unsupportedURL, .badURL, .dataLengthExceedsMaximum].contains(code)
                    ? .invalidInput : .failed
            }
        }
    }

    func addPhotoItems(_ items: [PhotosPickerItem], requiredCount: Int) async {
        let requests = items.map { item in
            PhotoVideoImportRequest {
                guard let video = try await item.loadTransferable(type: PickedPhotoVideo.self) else {
                    throw CocoaError(.fileReadUnknown)
                }
                return video
            }
        }
        await addPhotoRequests(requests, requiredCount: requiredCount)
    }

    func addPhotoRequests(_ requests: [PhotoVideoImportRequest], requiredCount: Int) async {
        await performImport { token in
            guard requiredCount > 0, requests.count == requiredCount else {
                self.localState = .invalidCount(required: requiredCount, actual: requests.count)
                return
            }
            self.localState = .loading
            defer { self.mediaStore.endImport(token) }
            do {
                var importedSources: [VideoSource] = []
                for request in requests {
                    try Task.checkCancellation()
                    let pickedVideo = try await request.load()
                    defer { pickedVideo.removeTemporaryFile() }
                    guard self.isCurrent(token) else { return }
                    let url = try self.mediaStore.importVideo(from: pickedVideo.temporaryURL, transaction: token)
                    let number = importedSources.count + 1
                    importedSources.append(.file(
                        url: url,
                        title: AppText.t(ja: "写真動画 \(number)", en: "Photos Video \(number)")
                    ))
                }
                guard self.isCurrent(token) else { return }
                self.setSources(importedSources)
                self.localState = .completed(total: requiredCount, selected: requiredCount, replaced: true)
            } catch {
                guard self.isCurrent(token) else { return }
                self.localState = .failed
            }
        }
    }

    private func performImport(_ operation: @escaping @MainActor (UUID) async -> Void) async {
        invalidateImports()
        let token = generation
        let task = Task { @MainActor in
            defer {
                if self.generation == token {
                    self.importTask = nil
                    if self.youtubeState == .loading { self.youtubeState = .idle }
                    if self.localState == .loading { self.localState = .idle }
                }
            }
            guard !Task.isCancelled else { return }
            await operation(token)
        }
        importTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func isCurrent(_ token: UUID) -> Bool {
        generation == token && !Task.isCancelled
    }

    private func setSources(_ sources: [VideoSource]) {
        mediaStore.setReferences(owner: selectionOwner, sources: sources)
        self.sources = sources
    }

    private func localizedStatus(_ state: VideoImportState, isYouTube: Bool) -> String? {
        guard let ja = state.message(isYouTube: isYouTube, japanese: true),
              let en = state.message(isYouTube: isYouTube, japanese: false) else { return nil }
        return AppText.t(ja: ja, en: en)
    }

    deinit {
        importTask?.cancel()
        let store = mediaStore
        let owner = selectionOwner
        Task { @MainActor in store.clearReferences(owner: owner) }
    }
}

struct PhotoVideoImportRequest {
    let load: @MainActor () async throws -> PickedPhotoVideo
}

struct PickedPhotoVideo: Transferable, Sendable {
    private let file: TransferredVideoFile
    var temporaryURL: URL { file.url }

    init(temporaryURL: URL) {
        file = TransferredVideoFile(url: temporaryURL)
    }

    func removeTemporaryFile() {
        file.remove()
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.temporaryURL)
        } importing: { received in
            let fileExtension = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let directory = PhotoTransferStorage.directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let copyURL = directory
                .appendingPathComponent("fliclip-picked-\(UUID().uuidString).\(fileExtension)")
            let video = PickedPhotoVideo(temporaryURL: copyURL)
            try FileManager.default.copyItem(at: received.file, to: copyURL)
            return video
        }
    }
}

private enum PhotoTransferStorage {
    static let directory: URL = {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FliClipTransfers", isDirectory: true)
        // Initialization runs once, before this process can create a transfer in this directory.
        let abandoned = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        for file in abandoned where file.lastPathComponent.hasPrefix("fliclip-picked-") {
            try? FileManager.default.removeItem(at: file)
        }
        return directory
    }()
}

private final class TransferredVideoFile: @unchecked Sendable {
    let url: URL
    private let lock = NSLock()

    init(url: URL) { self.url = url }

    func remove() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: url)
    }

    deinit { remove() }
}

struct YouTubeCatalogEntry: Hashable {
    let id: String
    let title: String
}

private struct ContinuationClient {
    let apiKey: String
    let clientName: String
    let clientVersion: String
}

struct YouTubeCatalogFetcher {
    private static let maxInputCharacters = 2_000
    private static let maxInputLines = 48
    private static let maxTitleCharacters = 160
    private static let maxContinuationPages = 10
    private static let maxCatalogEntries = 500
    private let loadData: (URLRequest) async throws -> (Data, URLResponse)

    init(loadData: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
        try await URLSession.shared.data(for: $0)
    }) {
        self.loadData = loadData
    }

    func validateInput(_ input: String) throws {
        _ = try sanitizedInputLines(from: input)
    }

    func shouldReplaceSources(for input: String) -> Bool {
        guard let lines = try? sanitizedInputLines(from: input) else {
            return false
        }
        return lines.contains { isListInput($0) }
    }

    func videoEntries(from input: String) async throws -> [YouTubeCatalogEntry] {
        let lines = try sanitizedInputLines(from: input)

        var entries: [YouTubeCatalogEntry] = []
        for line in lines {
            try Task.checkCancellation()
            if !isListInput(line), let directID = extractDirectVideoID(from: line) {
                let url = titleLookupURL(for: line, videoID: directID)
                if let url {
                    let html = try await fetchHTML(from: url)
                    if let title = extractStandaloneTitle(fromHTML: html) {
                        entries.append(YouTubeCatalogEntry(id: directID, title: title))
                    }
                }
                continue
            }

            guard let url = normalizedURL(from: line) else {
                continue
            }

            let catalogURL = normalizedCatalogURL(url)
            let html = try await fetchHTML(from: catalogURL)
            entries.append(contentsOf: extractVideoEntries(fromHTML: html, sourceURL: catalogURL))
            if isListInput(line) {
                entries.append(contentsOf: try await fetchContinuationVideoEntries(
                    fromHTML: html,
                    sourceURL: catalogURL,
                    existingEntries: entries
                ))
            }
        }

        return Array(uniqueVideoEntries(entries).prefix(Self.maxCatalogEntries))
    }

    func normalizedCatalogURL(_ url: URL) -> URL {
        if let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "list" })?.value, !list.isEmpty {
            var components = URLComponents(string: "https://www.youtube.com/playlist")!
            components.queryItems = [URLQueryItem(name: "list", value: list)]
            return components.url!
        }
        if isListInput(url.absoluteString),
           !url.pathComponents.contains(where: { ["videos", "shorts", "streams", "playlist"].contains($0) }) {
            return url.appendingPathComponent("videos")
        }
        return url
    }

    func isListInput(_ rawValue: String) -> Bool {
        let value = rawValue.trimmedForFliClip
        guard let url = normalizedURL(from: value),
              let host = url.host(percentEncoded: false)?.lowercased(),
              isAllowedYouTubeListHost(host) else {
            return false
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if components?.queryItems?.contains(where: { $0.name == "list" }) == true {
            return true
        }

        let path = url.pathComponents
        if path.contains("playlist") || path.contains("videos") || path.contains("streams") {
            return true
        }
        if path.contains("shorts"), extractDirectVideoID(from: value) == nil {
            return true
        }
        if path.contains(where: { $0.hasPrefix("@") || $0 == "channel" || $0 == "c" || $0 == "user" }) {
            return extractDirectVideoID(from: value) == nil
        }

        return false
    }

    private func fetchHTML(from url: URL) async throws -> String {
        guard isAllowedYouTubeURL(url) else {
            throw URLError(.unsupportedURL)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("Mozilla/5.0 FliClip/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await loadData(request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }

        return String(decoding: data, as: UTF8.self)
    }

    private func fetchContinuationVideoEntries(
        fromHTML html: String,
        sourceURL: URL,
        existingEntries: [YouTubeCatalogEntry]
    ) async throws -> [YouTubeCatalogEntry] {
        guard let client = extractContinuationClient(fromHTML: html) else {
            return []
        }

        var entries = existingEntries
        var additionalEntries: [YouTubeCatalogEntry] = []
        var seenTokens: Set<String> = []
        var pendingTokens = extractContinuationTokens(fromHTML: html, sourceURL: sourceURL)
        let targetID = catalogTargetID(fromHTML: html, sourceURL: sourceURL)
        var fetchedPageCount = 0

        while !pendingTokens.isEmpty,
              fetchedPageCount < Self.maxContinuationPages,
              entries.count < Self.maxCatalogEntries {
            try Task.checkCancellation()
            let token = pendingTokens.removeFirst()
            guard seenTokens.insert(token).inserted else {
                continue
            }

            let data = try await fetchContinuationData(
                token: token,
                client: client,
                sourceURL: sourceURL
            )
            fetchedPageCount += 1

            let pageEntries = extractVideoEntries(fromJSONData: data, targetID: targetID)
            for entry in pageEntries where !entries.contains(where: { $0.id == entry.id }) {
                entries.append(entry)
                additionalEntries.append(entry)
                if entries.count >= Self.maxCatalogEntries {
                    break
                }
            }

            for nextToken in extractContinuationTokens(fromJSONData: data, targetID: targetID) where !seenTokens.contains(nextToken) {
                pendingTokens.append(nextToken)
            }
        }

        return additionalEntries
    }

    private func fetchContinuationData(
        token: String,
        client: ContinuationClient,
        sourceURL: URL
    ) async throws -> Data {
        var components = URLComponents(string: "https://www.youtube.com/youtubei/v1/browse")
        components?.queryItems = [URLQueryItem(name: "key", value: client.apiKey)]
        guard let url = components?.url else {
            throw URLError(.badURL)
        }

        let body: [String: Any] = [
            "context": [
                "client": [
                    "clientName": client.clientName,
                    "clientVersion": client.clientVersion
                ]
            ],
            "continuation": token
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("Mozilla/5.0 FliClip/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(sourceURL.absoluteString, forHTTPHeaderField: "Referer")

        let (data, response) = try await loadData(request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    func extractDirectVideoID(from rawValue: String) -> String? {
        let value = rawValue.trimmedForFliClip
        if isValidVideoID(value) {
            return value
        }

        guard let url = normalizedURL(from: value),
              let host = url.host(percentEncoded: false)?.lowercased() else {
            return nil
        }

        if host == "youtu.be" {
            return url.pathComponents.dropFirst().first(where: isValidVideoID)
        }

        guard isAllowedYouTubeHost(host) else {
            return nil
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let id = components?.queryItems?.first(where: { $0.name == "v" })?.value,
           isValidVideoID(id) {
            return id
        }

        let path = url.pathComponents
        if let shortsIndex = path.firstIndex(of: "shorts"),
           path.indices.contains(path.index(after: shortsIndex)) {
            let id = path[path.index(after: shortsIndex)]
            return isValidVideoID(id) ? id : nil
        }
        if let embedIndex = path.firstIndex(of: "embed"),
           path.indices.contains(path.index(after: embedIndex)) {
            let id = path[path.index(after: embedIndex)]
            return isValidVideoID(id) ? id : nil
        }

        return nil
    }

    private func titleLookupURL(for rawValue: String, videoID: String) -> URL? {
        if let url = normalizedURL(from: rawValue),
           isAllowedYouTubeURL(url) {
            return url
        }

        return URL(string: "https://www.youtube.com/watch?v=\(videoID)")
    }

    private func normalizedURL(from value: String) -> URL? {
        let trimmed = value.trimmedForFliClip
        guard !trimmed.isEmpty,
              !containsUnsafeControlCharacters(trimmed) else {
            return nil
        }

        let candidate: URL?
        if let url = URL(string: trimmed), url.scheme != nil {
            candidate = url
        } else {
            candidate = URL(string: "https://\(trimmed)")
        }

        guard let candidate,
              isAllowedYouTubeURL(candidate) else {
            return nil
        }
        return candidate
    }

    private func sanitizedInputLines(from input: String) throws -> [String] {
        let trimmed = input.trimmedForFliClip
        guard trimmed.count <= Self.maxInputCharacters else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        let lines = trimmed
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmedForFliClip }
            .filter { !$0.isEmpty }

        guard lines.count <= Self.maxInputLines else {
            throw URLError(.dataLengthExceedsMaximum)
        }

        for line in lines {
            guard !containsUnsafeControlCharacters(line),
                  isValidVideoID(line) || normalizedURL(from: line) != nil else {
                throw URLError(.unsupportedURL)
            }
        }

        return lines
    }

    private func isAllowedYouTubeURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host(percentEncoded: false)?.lowercased() else {
            return false
        }
        return isAllowedYouTubeHost(host)
    }

    private func isAllowedYouTubeHost(_ host: String) -> Bool {
        host == "youtu.be"
            || host == "youtube.com"
            || host.hasSuffix(".youtube.com")
            || host == "youtube-nocookie.com"
            || host.hasSuffix(".youtube-nocookie.com")
    }

    private func isAllowedYouTubeListHost(_ host: String) -> Bool {
        host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    private func containsUnsafeControlCharacters(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
        }
    }

    func extractVideoIDs(fromHTML html: String, sourceURL: URL) -> [String] {
        var ids: [String] = []
        let isShortsList = sourceURL.pathComponents.contains("shorts")

        if isShortsList {
            ids.append(contentsOf: matches(in: html, pattern: #"/shorts/([A-Za-z0-9_-]{11})"#))
        }

        ids.append(contentsOf: matches(in: html, pattern: #""videoId"\s*:\s*"([A-Za-z0-9_-]{11})""#))
        ids.append(contentsOf: matches(in: html, pattern: #"watch\?v=([A-Za-z0-9_-]{11})"#))
        ids.append(contentsOf: matches(in: html, pattern: #"shorts/([A-Za-z0-9_-]{11})"#))

        return uniqueVideoIDs(ids)
    }

    func extractVideoEntries(fromHTML html: String, sourceURL: URL) -> [YouTubeCatalogEntry] {
        if isListInput(sourceURL.absoluteString) {
            guard let data = extractInitialData(fromHTML: html),
                  let json = try? JSONSerialization.jsonObject(with: data),
                  let root = catalogRoot(from: json, sourceURL: sourceURL) else {
                return []
            }
            return videoEntries(in: catalogElements(from: root))
        }
        let titleMap = extractTitleMap(fromHTML: html)
        return extractVideoIDs(fromHTML: html, sourceURL: sourceURL).compactMap { id in
            guard let title = titleMap[id] ?? extractTitle(for: id, fromHTML: html) else {
                return nil
            }
            return YouTubeCatalogEntry(id: id, title: title)
        }
    }

    func extractVideoEntries(fromJSONData data: Data, targetID: String? = nil) -> [YouTubeCatalogEntry] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        return videoEntries(in: continuationElements(from: json, targetID: targetID))
    }

    private func videoEntries(in elements: [Any]) -> [YouTubeCatalogEntry] {
        var titlesByID: [String: String] = [:]
        var ids: [String] = []
        collectVideoTitles(from: elements, into: &titlesByID)
        collectVideoIDs(from: elements, into: &ids)

        return uniqueVideoIDs(ids).compactMap { id in
            guard let title = titlesByID[id] else {
                return nil
            }
            return YouTubeCatalogEntry(id: id, title: title)
        }
    }

    func extractContinuationTokens(fromHTML html: String, sourceURL: URL? = nil) -> [String] {
        guard let initialData = extractInitialData(fromHTML: html),
              let json = try? JSONSerialization.jsonObject(with: initialData) else {
            return []
        }
        let root: Any
        if let sourceURL {
            guard let selectedRoot = catalogRoot(from: json, sourceURL: sourceURL) else { return [] }
            root = selectedRoot
        } else {
            root = json
        }
        return extractContinuationTokens(fromJSONObject: catalogElements(from: root))
    }

    func extractContinuationTokens(fromJSONData data: Data, targetID: String? = nil) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        return extractContinuationTokens(fromJSONObject: continuationElements(from: json, targetID: targetID))
    }

    private func catalogRoot(from json: Any, sourceURL: URL) -> Any? {
        guard let dictionary = json as? [String: Any],
              let contents = dictionary["contents"] as? [String: Any] else { return nil }
        let isPlaylist = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "list" }) == true
            || sourceURL.pathComponents.contains("playlist")
        if isPlaylist,
           let watch = contents["twoColumnWatchNextResults"] as? [String: Any],
           let playlist = watch["playlist"] as? [String: Any] {
            return playlist["playlist"]
        }
        guard let browse = contents["twoColumnBrowseResultsRenderer"] as? [String: Any],
              let tabs = browse["tabs"] as? [[String: Any]] else { return nil }
        let renderers = tabs.compactMap { $0["tabRenderer"] as? [String: Any] }
        guard let tab = renderers.first(where: { $0["selected"] as? Bool == true })
            ?? (renderers.count == 1 ? renderers.first : nil),
              let content = tab["content"] else { return nil }
        if isPlaylist {
            return findCatalogRenderer("playlistVideoListRenderer", in: content)
        }
        return content
    }

    private func findCatalogRenderer(_ key: String, in value: Any) -> Any? {
        if let array = value as? [Any] {
            return array.lazy.compactMap { findCatalogRenderer(key, in: $0) }.first
        }
        guard let dictionary = value as? [String: Any] else { return nil }
        if let renderer = dictionary[key] { return renderer }
        for container in ["contents", "content", "sectionListRenderer", "itemSectionRenderer"] {
            if let child = dictionary[container],
               let renderer = findCatalogRenderer(key, in: child) { return renderer }
        }
        return nil
    }

    private func catalogElements(from value: Any) -> [Any] {
        if let array = value as? [Any] { return array.flatMap { catalogElements(from: $0) } }
        guard let dictionary = value as? [String: Any] else { return [] }
        for key in [
            "playlistVideoRenderer", "playlistPanelVideoRenderer", "videoRenderer",
            "gridVideoRenderer", "reelItemRenderer", "shortsLockupViewModel", "continuationItemRenderer"
        ] {
            if let renderer = dictionary[key] { return [renderer] }
        }
        return [
            "contents", "items", "content", "continuationItems", "richGridRenderer", "gridRenderer",
            "sectionListRenderer", "itemSectionRenderer", "richItemRenderer"
        ].flatMap { key in
            dictionary[key].map { catalogElements(from: $0) } ?? []
        }
    }

    private func continuationElements(from json: Any, targetID: String?) -> [Any] {
        guard let dictionary = json as? [String: Any] else { return [] }
        var commands: [[String: Any]] = []
        for key in ["onResponseReceivedActions", "onResponseReceivedEndpoints", "onResponseReceivedCommands"] {
            for action in dictionary[key] as? [[String: Any]] ?? [] {
                for command in ["appendContinuationItemsAction", "reloadContinuationItemsCommand"] {
                    if let body = action[command] as? [String: Any] {
                        commands.append(body)
                    }
                }
            }
        }
        if targetID == nil, commands.count > 1 {
            let targets = commands.compactMap { $0["targetId"] as? String }
            guard targets.count == commands.count, Set(targets).count == 1 else { return [] }
        }
        return commands.flatMap { body -> [Any] in
            guard let items = body["continuationItems"] else { return [] }
            if let targetID, body["targetId"] as? String != targetID { return [] }
            return catalogElements(from: items)
        }
    }

    private func catalogTargetID(fromHTML html: String, sourceURL: URL) -> String? {
        guard let data = extractInitialData(fromHTML: html),
              let json = try? JSONSerialization.jsonObject(with: data),
              let root = catalogRoot(from: json, sourceURL: sourceURL) as? [String: Any] else { return nil }
        return root["targetId"] as? String
            ?? (root["richGridRenderer"] as? [String: Any])?["targetId"] as? String
    }

    private func extractContinuationTokens(fromJSONObject json: Any) -> [String] {
        var tokens: [String] = []
        collectContinuationTokens(from: json, into: &tokens)
        return uniqueSafeStrings(tokens)
    }

    private func extractTitleMap(fromHTML html: String) -> [String: String] {
        guard let initialData = extractInitialData(fromHTML: html),
              let json = try? JSONSerialization.jsonObject(with: initialData) else {
            return [:]
        }

        var titlesByID: [String: String] = [:]
        collectVideoTitles(from: json, into: &titlesByID)
        return titlesByID
    }

    private func extractInitialData(fromHTML html: String) -> Data? {
        let markers = [
            "var ytInitialData =",
            "window[\"ytInitialData\"] =",
            "ytInitialData ="
        ]

        for marker in markers {
            guard let markerRange = html.range(of: marker),
                  let objectStart = html[markerRange.upperBound...].firstIndex(of: "{") else {
                continue
            }

            var depth = 0
            var isInString = false
            var isEscaped = false
            var index = objectStart

            while index < html.endIndex {
                let character = html[index]
                if isInString {
                    if isEscaped {
                        isEscaped = false
                    } else if character == "\\" {
                        isEscaped = true
                    } else if character == "\"" {
                        isInString = false
                    }
                } else {
                    if character == "\"" {
                        isInString = true
                    } else if character == "{" {
                        depth += 1
                    } else if character == "}" {
                        depth -= 1
                        if depth == 0 {
                            let objectEnd = html.index(after: index)
                            return String(html[objectStart..<objectEnd]).data(using: .utf8)
                        }
                    }
                }
                index = html.index(after: index)
            }
        }

        return nil
    }

    private func collectVideoTitles(from value: Any, into titlesByID: inout [String: String]) {
        if let dictionary = value as? [String: Any] {
            if let videoID = dictionary["videoId"] as? String,
               isValidVideoID(videoID),
               titlesByID[videoID] == nil,
               let title = title(from: dictionary) {
                titlesByID[videoID] = title
            }

            if let title = nestedItemTitle(from: dictionary),
               let nestedVideoID = firstVideoID(in: dictionary),
               titlesByID[nestedVideoID] == nil {
                titlesByID[nestedVideoID] = title
            }

            for child in dictionary.values {
                collectVideoTitles(from: child, into: &titlesByID)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectVideoTitles(from: child, into: &titlesByID)
            }
        }
    }

    private func collectVideoIDs(from value: Any, into ids: inout [String]) {
        if let dictionary = value as? [String: Any] {
            if let videoID = dictionary["videoId"] as? String,
               isValidVideoID(videoID) {
                ids.append(videoID)
            }

            for child in dictionary.values {
                collectVideoIDs(from: child, into: &ids)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectVideoIDs(from: child, into: &ids)
            }
        }
    }

    private func collectContinuationTokens(from value: Any, into tokens: inout [String]) {
        if let dictionary = value as? [String: Any] {
            if let continuationCommand = dictionary["continuationCommand"] as? [String: Any],
               let token = continuationCommand["token"] as? String {
                tokens.append(token)
            }

            for key in ["nextContinuationData", "reloadContinuationData"] {
                if let continuationData = dictionary[key] as? [String: Any],
                   let token = continuationData["continuation"] as? String {
                    tokens.append(token)
                }
            }

            for child in dictionary.values {
                collectContinuationTokens(from: child, into: &tokens)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectContinuationTokens(from: child, into: &tokens)
            }
        }
    }

    private func extractContinuationClient(fromHTML html: String) -> ContinuationClient? {
        guard let apiKey = firstRawCapturedString(
            in: html,
            pattern: #""INNERTUBE_API_KEY"\s*:\s*"([^"]+)""#
        ) ?? firstRawCapturedString(
            in: html,
            pattern: #""innertubeApiKey"\s*:\s*"([^"]+)""#
        ),
              let clientVersion = firstRawCapturedString(
                in: html,
                pattern: #""INNERTUBE_CONTEXT_CLIENT_VERSION"\s*:\s*"([^"]+)""#
              ) ?? firstRawCapturedString(
                in: html,
                pattern: #""clientVersion"\s*:\s*"([^"]+)""#
              ) else {
            return nil
        }

        let clientName = firstRawCapturedString(
            in: html,
            pattern: #""INNERTUBE_CLIENT_NAME"\s*:\s*"([^"]+)""#
        ) ?? "WEB"

        return ContinuationClient(
            apiKey: apiKey,
            clientName: clientName,
            clientVersion: clientVersion
        )
    }

    private func firstVideoID(in value: Any) -> String? {
        if let dictionary = value as? [String: Any] {
            if let videoID = dictionary["videoId"] as? String,
               isValidVideoID(videoID) {
                return videoID
            }

            for child in dictionary.values {
                if let videoID = firstVideoID(in: child) {
                    return videoID
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let videoID = firstVideoID(in: child) {
                    return videoID
                }
            }
        }

        return nil
    }

    private func nestedItemTitle(from dictionary: [String: Any]) -> String? {
        if let title = text(from: dictionary["accessibilityText"]) {
            return title
        }

        if let overlayMetadata = dictionary["overlayMetadata"] as? [String: Any],
           let title = text(from: overlayMetadata["primaryText"]) {
            return title
        }

        return nil
    }

    private func title(from dictionary: [String: Any]) -> String? {
        for key in ["title", "headline", "accessibilityText"] {
            if let title = text(from: dictionary[key]) {
                return title
            }
        }

        if let overlayMetadata = dictionary["overlayMetadata"] as? [String: Any],
           let title = text(from: overlayMetadata["primaryText"]) {
            return title
        }

        return nil
    }

    private func text(from value: Any?) -> String? {
        if let text = value as? String {
            return cleanTitle(text)
        }

        if let dictionary = value as? [String: Any] {
            if let text = dictionary["content"] as? String {
                return cleanTitle(text)
            }
            if let text = dictionary["simpleText"] as? String {
                return cleanTitle(text)
            }
            if let runs = dictionary["runs"] as? [[String: Any]] {
                let combined = runs.compactMap { $0["text"] as? String }.joined()
                return cleanTitle(combined)
            }
            if let accessibilityData = dictionary["accessibilityData"] as? [String: Any],
               let label = accessibilityData["label"] as? String {
                return cleanTitle(label)
            }
        }

        return nil
    }

    private func extractTitle(for videoID: String, fromHTML html: String) -> String? {
        let escapedID = NSRegularExpression.escapedPattern(for: videoID)
        let titleBeforeID = #""title"\s*:\s*\{\s*"runs"\s*:\s*\[\s*\{\s*"text"\s*:\s*"((?:\\.|[^"\\])*)""# +
            #"[\s\S]{0,1600}?"videoId"\s*:\s*""# + escapedID + #"""#
        let idBeforeTitle = #""videoId"\s*:\s*""# + escapedID + #"""# +
            #"[\s\S]{0,1600}?"title"\s*:\s*\{\s*"runs"\s*:\s*\[\s*\{\s*"text"\s*:\s*"((?:\\.|[^"\\])*)""#

        return firstCapturedString(in: html, pattern: titleBeforeID)
            ?? firstCapturedString(in: html, pattern: idBeforeTitle)
    }

    func extractStandaloneTitle(fromHTML html: String) -> String? {
        if let ogTitle = firstCapturedString(in: html, pattern: #"<meta\s+property="og:title"\s+content="([^"]+)""#) {
            return ogTitle
        }
        if let title = firstCapturedString(in: html, pattern: #"<title>([\s\S]*?)</title>"#) {
            return title.replacingOccurrences(of: " - YouTube", with: "")
        }
        return nil
    }

    private func matches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { result in
            guard result.numberOfRanges > 1,
                  let matchRange = Range(result.range(at: 1), in: text) else {
                return nil
            }
            let value = String(text[matchRange])
            return isValidVideoID(value) ? value : nil
        }
    }

    private func firstCapturedString(in text: String, pattern: String) -> String? {
        guard let value = firstRawCapturedString(in: text, pattern: pattern) else {
            return nil
        }
        return cleanTitle(value)
    }

    private func firstRawCapturedString(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, range: range),
              result.numberOfRanges > 1,
              let matchRange = Range(result.range(at: 1), in: text) else {
            return nil
        }

        return String(text[matchRange])
    }

    private func uniqueVideoIDs(_ ids: [String]) -> [String] {
        var seen: Set<String> = []
        return ids.filter { id in
            guard isValidVideoID(id), !seen.contains(id) else {
                return false
            }
            seen.insert(id)
            return true
        }
    }

    private func uniqueVideoEntries(_ entries: [YouTubeCatalogEntry]) -> [YouTubeCatalogEntry] {
        var entriesByID: [String: YouTubeCatalogEntry] = [:]
        var orderedIDs: [String] = []

        for entry in entries where isValidVideoID(entry.id) {
            if entriesByID[entry.id] == nil {
                orderedIDs.append(entry.id)
                entriesByID[entry.id] = entry
            }
        }

        return orderedIDs.compactMap { entriesByID[$0] }
    }

    private func uniqueSafeStrings(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { value in
            guard !value.isEmpty,
                  value.count <= 8_000,
                  !containsUnsafeControlCharacters(value),
                  !seen.contains(value) else {
                return false
            }
            seen.insert(value)
            return true
        }
    }

    private func cleanTitle(_ rawValue: String) -> String? {
        let decodedJSON = decodeJSONString(rawValue)
        var cleaned = decodedJSON
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "\\/", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let accessibilitySuffixPatterns = [
            #",\s*[^,]+回視聴\s*-\s*ショート動画を再生$"#,
            #",\s*[\d,.\sKMBT万億]+views\s*-\s*play Short$"#,
            #",\s*[\d,.\sKMBT万億]+views\s*-\s*play shorts?$"#
        ]
        for pattern in accessibilitySuffixPatterns {
            cleaned = cleaned.replacingOccurrences(
                of: pattern,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        let safeScalars = cleaned.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        }
        cleaned = String(String.UnicodeScalarView(safeScalars))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if cleaned.count > Self.maxTitleCharacters {
            cleaned = String(cleaned.prefix(Self.maxTitleCharacters))
        }

        return cleaned.isEmpty ? nil : cleaned
    }

    private func decodeJSONString(_ value: String) -> String {
        let json = "\"\(value)\""
        guard let data = json.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(String.self, from: data) else {
            return value
        }
        return decoded
    }

    private func isValidVideoID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
    }
}
