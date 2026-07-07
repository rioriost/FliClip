import XCTest
@testable import FliClip

final class VideoSourceTests: XCTestCase {
    func testIDsAreStableAndNamespaced() {
        XCTAssertEqual(VideoSource.youtube(id: "AAAAABBBBB1", title: "Clip").id, "youtube:AAAAABBBBB1")
        XCTAssertEqual(VideoSource.photos(localIdentifier: "asset-id", title: "Photo").id, "photos:asset-id")
        XCTAssertEqual(
            VideoSource.file(url: URL(string: "file:///tmp/clip.mov")!, title: "File").id,
            "file:file:///tmp/clip.mov"
        )
    }

    func testTitleAndKindLabels() {
        let youtube = VideoSource.youtube(id: "AAAAABBBBB1", title: "YouTube Title")
        let photos = VideoSource.photos(localIdentifier: "asset-id", title: "Photos Title")
        let file = VideoSource.file(url: URL(fileURLWithPath: "/tmp/clip.mov"), title: "File Title")

        XCTAssertEqual(youtube.title, "YouTube Title")
        XCTAssertEqual(photos.title, "Photos Title")
        XCTAssertEqual(file.title, "File Title")
        XCTAssertEqual(youtube.kindLabel, "YouTube")
        XCTAssertFalse(photos.kindLabel.isEmpty)
        XCTAssertFalse(file.kindLabel.isEmpty)
    }

    func testTrimmedForFliClipRemovesOuterWhitespaceOnly() {
        XCTAssertEqual("  hello world\n".trimmedForFliClip, "hello world")
        XCTAssertEqual("\tline one\nline two  ".trimmedForFliClip, "line one\nline two")
    }
}
