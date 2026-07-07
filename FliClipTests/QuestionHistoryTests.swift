import XCTest
@testable import FliClip

@MainActor
final class QuestionHistoryTests: XCTestCase {
    private let defaultsKey = "st.rio.fliclip.questionHistorySessions"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        super.tearDown()
    }

    func testRecordGameStoresUniqueSourcesNewestFirst() {
        let store = QuestionHistoryStore()
        let first = VideoSource.youtube(id: "AAAAABBBBB1", title: "First")
        let second = VideoSource.youtube(id: "AAAAABBBBB2", title: "Second")

        let session = store.recordGame(sources: [first, second, first])

        XCTAssertEqual(session?.entries.map(\.title), ["First", "Second"])
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertEqual(store.entries(page: 0, pageSize: 12).map(\.title), ["First", "Second"])
    }

    func testPaginationHandlesBounds() {
        let store = QuestionHistoryStore()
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
        let store = QuestionHistoryStore()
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
        let store = QuestionHistoryStore()
        _ = store.recordGame(sources: [.youtube(id: "AAAAABBBBB1", title: "One")])

        store.clear()
        let reloaded = QuestionHistoryStore()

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
}
