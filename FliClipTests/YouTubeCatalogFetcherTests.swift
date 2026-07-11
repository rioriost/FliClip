import XCTest
@testable import FliClip

final class YouTubeCatalogFetcherTests: XCTestCase {
    private let fetcher = YouTubeCatalogFetcher()

    func testListInputDetection() {
        XCTAssertTrue(fetcher.isListInput("https://www.youtube.com/@Tier_Hebiyoi/shorts"))
        XCTAssertTrue(fetcher.isListInput("youtube.com/@Tier_Hebiyoi/videos"))
        XCTAssertTrue(fetcher.isListInput("https://www.youtube.com/playlist?list=PL123"))
        XCTAssertFalse(fetcher.isListInput("https://www.youtube.com/shorts/AAAAABBBBB1"))
        XCTAssertFalse(fetcher.isListInput("AAAAABBBBB1"))
    }

    func testDirectVideoIDExtraction() {
        XCTAssertEqual(fetcher.extractDirectVideoID(from: "AAAAABBBBB1"), "AAAAABBBBB1")
        XCTAssertEqual(fetcher.extractDirectVideoID(from: "https://youtu.be/AAAAABBBBB2"), "AAAAABBBBB2")
        XCTAssertEqual(fetcher.extractDirectVideoID(from: "https://www.youtube.com/watch?v=AAAAABBBBB3"), "AAAAABBBBB3")
        XCTAssertEqual(fetcher.extractDirectVideoID(from: "https://www.youtube.com/shorts/AAAAABBBBB4"), "AAAAABBBBB4")
        XCTAssertEqual(fetcher.extractDirectVideoID(from: "https://www.youtube.com/embed/AAAAABBBBB5"), "AAAAABBBBB5")
        XCTAssertNil(fetcher.extractDirectVideoID(from: "https://example.com/watch?v=AAAAABBBBB6"))
        XCTAssertNil(fetcher.extractDirectVideoID(from: "javascript:alert(1)"))
        XCTAssertNil(fetcher.extractDirectVideoID(from: "file:///tmp/AAAAABBBBB7"))
    }

    func testVideoEntriesRejectsNonYouTubeURLsBeforeNetworkAccess() async {
        do {
            _ = try await fetcher.videoEntries(from: "https://example.com/watch?v=AAAAABBBBB1")
            XCTFail("Expected non-YouTube URL to be rejected")
        } catch {
            XCTAssertNotNil(error)
        }
    }

    func testVideoEntriesRejectsOversizedInputBeforeNetworkAccess() async {
        do {
            _ = try await fetcher.videoEntries(from: String(repeating: "A", count: 2_001))
            XCTFail("Expected oversized input to be rejected")
        } catch {
            XCTAssertNotNil(error)
        }
    }

    func testExtractVideoEntriesFromInitialData() throws {
        let html = """
        <script>
        var ytInitialData = {
          "contents": [
            {
              "videoId": "AAAAABBBBB1",
              "title": { "runs": [ { "text": "First Clip" } ] }
            },
            {
              "videoId": "AAAAABBBBB2",
              "accessibilityText": {
                "accessibilityData": {
                  "label": "Second Clip, 1,234 views - play Short"
                }
              }
            }
          ]
        };
        </script>
        <a href="/shorts/AAAAABBBBB1"></a>
        <a href="/shorts/AAAAABBBBB2"></a>
        """
        let entries = fetcher.extractVideoEntries(
            fromHTML: html,
            sourceURL: try XCTUnwrap(URL(string: "https://www.youtube.com/@sample/shorts"))
        )

        XCTAssertEqual(entries, [
            YouTubeCatalogEntry(id: "AAAAABBBBB1", title: "First Clip"),
            YouTubeCatalogEntry(id: "AAAAABBBBB2", title: "Second Clip")
        ])
    }

    func testExtractContinuationTokensFromInitialData() throws {
        let html = """
        <script>
        var ytInitialData = {
          "contents": {
            "continuationItemRenderer": {
              "continuationEndpoint": {
                "continuationCommand": {
                  "token": "CONTINUATION_TOKEN_A"
                }
              }
            }
          }
        };
        </script>
        """

        XCTAssertEqual(fetcher.extractContinuationTokens(fromHTML: html), ["CONTINUATION_TOKEN_A"])
    }

    func testExtractVideoEntriesAndNextContinuationFromContinuationJSON() throws {
        let json = """
        {
          "onResponseReceivedActions": [
            {
              "appendContinuationItemsAction": {
                "continuationItems": [
                  {
                    "richItemRenderer": {
                      "content": {
                        "reelItemRenderer": {
                          "videoId": "AAAAABBBBB3",
                          "headline": { "simpleText": "Paged Short" }
                        }
                      }
                    }
                  },
                  {
                    "continuationItemRenderer": {
                      "continuationEndpoint": {
                        "continuationCommand": {
                          "token": "CONTINUATION_TOKEN_B"
                        }
                      }
                    }
                  }
                ]
              }
            }
          ]
        }
        """.data(using: .utf8)!

        XCTAssertEqual(fetcher.extractVideoEntries(fromJSONData: json), [
            YouTubeCatalogEntry(id: "AAAAABBBBB3", title: "Paged Short")
        ])
        XCTAssertEqual(fetcher.extractContinuationTokens(fromJSONData: json), ["CONTINUATION_TOKEN_B"])
    }

    func testExtractVideoIDsDeduplicatesAndFiltersInvalidValues() throws {
        let html = """
        <a href="/shorts/AAAAABBBBB1"></a>
        <a href="/shorts/AAAAABBBBB1"></a>
        <script>{"videoId":"INVALID","videoId":"AAAAABBBBB2"}</script>
        <a href="/watch?v=AAAAABBBBB3"></a>
        """
        let ids = fetcher.extractVideoIDs(
            fromHTML: html,
            sourceURL: try XCTUnwrap(URL(string: "https://www.youtube.com/@sample/shorts"))
        )

        XCTAssertEqual(ids, ["AAAAABBBBB1", "AAAAABBBBB2", "AAAAABBBBB3"])
    }

    func testExtractStandaloneTitle() {
        XCTAssertEqual(
            fetcher.extractStandaloneTitle(fromHTML: #"<meta property="og:title" content="A &amp; B">"#),
            "A & B"
        )
        XCTAssertEqual(
            fetcher.extractStandaloneTitle(fromHTML: "<html><title>Standalone - YouTube</title></html>"),
            "Standalone"
        )
    }

    func testTitlesAreSanitizedAndLengthLimited() {
        let longTitle = String(repeating: "A", count: 220)
        let title = fetcher.extractStandaloneTitle(fromHTML: #"<meta property="og:title" content="\#(longTitle)&#10;B">"#)

        XCTAssertEqual(title?.count, 160)
        XCTAssertFalse(title?.contains("\n") == true)
    }
}
