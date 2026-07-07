import Foundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class VideoLibrary: ObservableObject {
    @Published private(set) var sources: [VideoSource] = []
    @Published var youtubeInput = ""
    @Published private(set) var isImportingYouTube = false
    @Published private(set) var youtubeImportStatus: String?
    @Published private(set) var localImportStatus: String?

    private let youTubeFetcher = YouTubeCatalogFetcher()

    func addYouTubeEntries(targetPairCount: Int) async {
        let input = youtubeInput.trimmedForFliClip
        guard !input.isEmpty, !isImportingYouTube else {
            return
        }

        isImportingYouTube = true
        youtubeImportStatus = AppText.t(ja: "YouTubeリストを取得中...", en: "Loading YouTube sources...")

        defer {
            isImportingYouTube = false
        }

        do {
            let shouldReplaceSources = youTubeFetcher.shouldReplaceSources(for: input)
            let entries = try await youTubeFetcher.videoEntries(from: input)
            let selectedEntries = Array(entries.shuffled().prefix(max(1, targetPairCount)))
            if shouldReplaceSources, !entries.isEmpty {
                sources.removeAll()
            }
            localImportStatus = nil
            var addedCount = 0

            for entry in selectedEntries where !sources.contains(where: { $0.id == "youtube:\(entry.id)" }) {
                sources.append(.youtube(id: entry.id, title: entry.title))
                addedCount += 1
            }

            if entries.isEmpty {
                youtubeImportStatus = AppText.t(ja: "動画IDとタイトルを取得できませんでした。", en: "No video IDs and titles found.")
            } else {
                youtubeImportStatus = shouldReplaceSources
                    ? AppText.t(ja: "\(entries.count)件から\(addedCount)件を設定しました。", en: "Set \(addedCount) of \(entries.count) videos.")
                    : AppText.t(ja: "\(entries.count)件から\(addedCount)件を追加しました。", en: "Added \(addedCount) of \(entries.count) videos.")
                youtubeInput = ""
            }
        } catch {
            youtubeImportStatus = AppText.t(ja: "YouTubeリストを取得できませんでした。", en: "Could not load YouTube sources.")
        }
    }

    func addPhotoItems(_ items: [PhotosPickerItem], requiredCount: Int) async {
        guard validateLocalSelectionCount(items.count, requiredCount: requiredCount) else {
            sources = []
            return
        }

        localImportStatus = AppText.t(ja: "写真ライブラリから動画を読み込み中...", en: "Loading videos from Photos...")

        var newSources: [VideoSource] = []
        for (index, item) in items.enumerated() {
            guard let pickedVideo = try? await item.loadTransferable(type: PickedPhotoVideo.self),
                  let importedURL = try? copyPickedVideoToLibrary(pickedVideo.temporaryURL, index: index) else {
                continue
            }
            let title = AppText.t(ja: "写真動画 \(newSources.count + 1)", en: "Photos Video \(newSources.count + 1)")
            let source = VideoSource.file(url: importedURL, title: title)
            if !newSources.contains(where: { $0.id == source.id }) {
                newSources.append(source)
            }
        }

        guard validateLocalSelectionCount(newSources.count, requiredCount: requiredCount) else {
            sources = []
            return
        }

        sources = newSources
        youtubeImportStatus = nil
        localImportStatus = AppText.t(ja: "\(requiredCount)本の動画を設定しました。", en: "Set \(requiredCount) videos.")
    }

    private func validateLocalSelectionCount(_ count: Int, requiredCount: Int) -> Bool {
        guard count == requiredCount else {
            localImportStatus = AppText.t(
                ja: "\(requiredCount)本の動画を選択してください。現在は\(count)本です。",
                en: "Select \(requiredCount) videos. Current selection: \(count)."
            )
            return false
        }
        return true
    }

    private func copyPickedVideoToLibrary(_ sourceURL: URL, index: Int) throws -> URL {
        let directory = try localVideoDirectory()
        let fileExtension = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension
        let destinationURL = directory.appendingPathComponent("photos-\(Date().timeIntervalSince1970)-\(index)-\(UUID().uuidString).\(fileExtension)")
        try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    private func localVideoDirectory() throws -> URL {
        let directory = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImportedVideos", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}

private struct PickedPhotoVideo: Transferable {
    let temporaryURL: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.temporaryURL)
        } importing: { received in
            let fileExtension = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("fliclip-picked-\(UUID().uuidString).\(fileExtension)")
            try FileManager.default.copyItem(at: received.file, to: copyURL)
            return PickedPhotoVideo(temporaryURL: copyURL)
        }
    }
}

struct YouTubeCatalogEntry: Hashable {
    let id: String
    let title: String
}

struct YouTubeCatalogFetcher {
    private static let maxInputCharacters = 2_000
    private static let maxInputLines = 48
    private static let maxTitleCharacters = 160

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
            if !isListInput(line), let directID = extractDirectVideoID(from: line) {
                let url = titleLookupURL(for: line, videoID: directID)
                if let url,
                   url.host(percentEncoded: false)?.lowercased().contains("youtu") == true,
                   let html = try? await fetchHTML(from: url),
                   let title = extractStandaloneTitle(fromHTML: html) {
                    entries.append(YouTubeCatalogEntry(id: directID, title: title))
                }
                continue
            }

            guard let url = normalizedURL(from: line) else {
                continue
            }

            let html = try await fetchHTML(from: url)
            entries.append(contentsOf: extractVideoEntries(fromHTML: html, sourceURL: url))
        }

        return uniqueVideoEntries(entries)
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

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }

        return String(decoding: data, as: UTF8.self)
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
        let titleMap = extractTitleMap(fromHTML: html)
        return extractVideoIDs(fromHTML: html, sourceURL: sourceURL).compactMap { id in
            guard let title = titleMap[id] ?? extractTitle(for: id, fromHTML: html) else {
                return nil
            }
            return YouTubeCatalogEntry(id: id, title: title)
        }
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
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, range: range),
              result.numberOfRanges > 1,
              let matchRange = Range(result.range(at: 1), in: text) else {
            return nil
        }

        return cleanTitle(String(text[matchRange]))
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
