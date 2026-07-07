import XCTest
@testable import FliClip

@MainActor
final class VideoLibraryTests: XCTestCase {
    func testEmptyYouTubeInputDoesNothing() async {
        let library = VideoLibrary()
        library.youtubeInput = "   \n"

        await library.addYouTubeEntries(targetPairCount: 6)

        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertNil(library.youtubeImportStatus)
        XCTAssertFalse(library.isImportingYouTube)
    }

    func testInvalidYouTubeInputSetsNoIDStatusWithoutNetwork() async {
        let library = VideoLibrary()
        library.youtubeInput = "not a url with spaces"

        await library.addYouTubeEntries(targetPairCount: 6)

        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertTrue(library.youtubeImportStatus?.contains(AppText.t(ja: "取得できませんでした", en: "No video IDs")) == true)
        XCTAssertFalse(library.isImportingYouTube)
    }

    func testFetcherReplacementDetectionAcrossMultipleLines() {
        let fetcher = YouTubeCatalogFetcher()
        let input = """
        AAAAABBBBB1
        https://www.youtube.com/@Tier_Hebiyoi/shorts
        """

        XCTAssertTrue(fetcher.shouldReplaceSources(for: input))
        XCTAssertFalse(fetcher.shouldReplaceSources(for: "AAAAABBBBB1\nhttps://youtu.be/AAAAABBBBB2"))
    }
}
