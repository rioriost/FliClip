import XCTest
@testable import FliClip

@MainActor
final class QuestionHistoryTests: XCTestCase {
    private let defaultsKey = "st.rio.fliclip.questionHistorySessions"
    private var environment: MediaTestEnvironment!

    override func setUpWithError() throws {
        environment = try MediaTestEnvironment()
    }

    override func tearDown() {
        environment.cleanUp()
        environment = nil
        super.tearDown()
    }

    func testRecordGameStoresUniqueSourcesNewestFirst() {
        let store = makeStore()
        let first = VideoSource.youtube(id: "AAAAABBBBB1", title: "First")
        let second = VideoSource.youtube(id: "AAAAABBBBB2", title: "Second")

        let session = store.recordGame(sources: [first, second, first])

        XCTAssertEqual(session?.entries.map(\.title), ["First", "Second"])
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.entries(page: 0, pageSize: 12).map(\.title), ["First", "Second"])
    }

    func testPaginationHandlesBounds() {
        let store = makeStore()
        _ = store.recordGame(sources: (0..<13).map { index in
            VideoSource.youtube(id: "VIDEOID\(String(format: "%04d", index))", title: "Video \(index)")
        })

        XCTAssertEqual(store.pageCount(pageSize: 12), 2)
        XCTAssertEqual(store.entries(page: 0, pageSize: 12).count, 12)
        XCTAssertEqual(store.entries(page: 1, pageSize: 12).count, 1)
        XCTAssertEqual(store.entries(page: 99, pageSize: 12), [])
        XCTAssertEqual(store.entries(page: 0, pageSize: 0), [])
        XCTAssertEqual(store.pageCount(pageSize: 0), 1)
    }

    func testShareTextOnlyIncludesShareableURLs() {
        let store = makeStore()
        let session = store.recordGame(sources: [
            .youtube(id: "AAAAABBBBB1", title: "YouTube"),
            .photos(localIdentifier: "local", title: "Local Photo"),
            .file(url: URL(string: "file:///tmp/sample.mov")!, title: "File")
        ])

        let text = store.shareText(for: session)

        XCTAssertNotNil(text)
        XCTAssertTrue(text?.contains("https://www.youtube.com/watch?v=AAAAABBBBB1") == true)
        XCTAssertTrue(text?.contains("file:///tmp/sample.mov") == true)
        XCTAssertFalse(text?.contains("Local Photo") == true)
    }

    func testClearRemovesPersistedSessions() {
        let store = makeStore()
        _ = store.recordGame(sources: [.youtube(id: "AAAAABBBBB1", title: "One")])

        store.clear()
        let reloaded = makeStore()

        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertTrue(reloaded.sessions.isEmpty)
    }

    func testHistoryVideoSourceMapping() {
        let youtube = HistoryVideoSource(source: .youtube(id: "AAAAABBBBB1", title: "Clip"))
        let file = HistoryVideoSource(source: .file(url: URL(string: "file:///tmp/clip.mov")!, title: "File"))

        XCTAssertEqual(youtube.title, "Clip")
        XCTAssertEqual(youtube.thumbnailURL?.absoluteString, "https://i.ytimg.com/vi/AAAAABBBBB1/hqdefault.jpg")
        XCTAssertEqual(youtube.shareURLString, "https://www.youtube.com/watch?v=AAAAABBBBB1")
        XCTAssertEqual(file.shareURLString, "file:///tmp/clip.mov")
    }

    func testManagedHistoryUsesRelativeFileNameAndResolvesAgainstCurrentRoot() throws {
        let oldRoot = environment.root.appendingPathComponent("old")
        let newRoot = environment.root.appendingPathComponent("new")
        let source = HistoryVideoSource(
            source: .file(url: oldRoot.appendingPathComponent("photos-clip.mov"), title: "Clip"),
            managedDirectory: oldRoot
        )
        XCTAssertEqual(source, .managedFile(fileName: "photos-clip.mov", title: "Clip"))
        let encoded = try JSONEncoder().encode(source)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(oldRoot.path))
        let decoded = try JSONDecoder().decode(HistoryVideoSource.self, from: encoded)
        XCTAssertEqual(
            decoded.videoSource(in: newRoot),
            .file(url: newRoot.appendingPathComponent("photos-clip.mov"), title: "Clip")
        )
    }

    func testLegacyManagedHistoryMigratesBeforeGarbageCollection() throws {
        let restoredURL = try environment.managedVideo("legacy")
        let oldURL = URL(fileURLWithPath: "/old-container/Library/Application Support/ImportedVideos/photos-legacy.mov")
        let entry = QuestionHistoryEntry(id: UUID(), source: .file(urlString: oldURL.absoluteString, title: "Legacy"), playedAt: Date())
        let session = QuestionHistorySession(id: UUID(), playedAt: Date(), entries: [entry])
        environment.defaults.set(try JSONEncoder().encode([session]), forKey: defaultsKey)

        let store = makeStore()

        let restoredEntry = try XCTUnwrap(store.sessions.first?.entries.first)
        XCTAssertEqual(restoredEntry.id, entry.id)
        XCTAssertEqual(restoredEntry.source, .managedFile(fileName: restoredURL.lastPathComponent, title: "Legacy"))
        XCTAssertEqual(
            restoredEntry.source.videoSource(in: environment.mediaStore.directory),
            .file(url: restoredURL, title: "Legacy")
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: restoredURL.path))
        let saved = try XCTUnwrap(environment.defaults.data(forKey: defaultsKey))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("old-container"))
    }

    func testExternalFilesAreNotMigratedIntoManagedStorage() {
        let external = HistoryVideoSource.file(urlString: "file:///external/ImportedVideos/photos-clip.mov", title: "External")
        XCTAssertEqual(external.migratingManagedReference(in: environment.mediaStore.directory), external)
    }

    func testHistoryEvictionAndClearKeepActiveGameAndPlaybackReferences() throws {
        let store = QuestionHistoryStore(defaults: environment.defaults, mediaStore: environment.mediaStore, maxSessionCount: 2)
        let first = VideoSource.file(url: try environment.managedVideo("first"), title: "First")
        _ = store.recordGame(sources: [first])
        let playback = environment.mediaStore.retain(sources: [first])
        let second = VideoSource.file(url: try environment.managedVideo("second"), title: "Second")
        _ = store.recordGame(sources: [second])
        environment.mediaStore.setReferences(owner: "active-game", sources: [second])
        let third = VideoSource.file(url: try environment.managedVideo("third"), title: "Third")
        _ = store.recordGame(sources: [third])
        XCTAssertEqual(store.sessions.count, 2)
        XCTAssertEqual(environment.managedFiles.count, 3)

        store.clear()

        XCTAssertEqual(Set(environment.managedFiles.map(\.lastPathComponent)), ["photos-first.mov", "photos-second.mov"])
        playback.release()
        XCTAssertEqual(environment.managedFiles.map(\.lastPathComponent), ["photos-second.mov"])
        environment.mediaStore.clearReferences(owner: "active-game")
        XCTAssertTrue(environment.managedFiles.isEmpty)
    }

    func testCorruptHistoryDoesNotDeletePotentiallyRecoverableVideos() throws {
        let file = try environment.managedVideo("recoverable")
        environment.defaults.set(Data("not json".utf8), forKey: defaultsKey)
        let store = makeStore()
        environment.mediaStore.setReferences(owner: "selection", sources: [])
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        store.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    private func makeStore() -> QuestionHistoryStore {
        QuestionHistoryStore(defaults: environment.defaults, mediaStore: environment.mediaStore)
    }
}
