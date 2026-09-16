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
          "contents": { "twoColumnBrowseResultsRenderer": { "tabs": [
            { "tabRenderer": { "selected": true, "content": { "richGridRenderer": { "contents": [
            { "richItemRenderer": { "content": { "reelItemRenderer": {
              "videoId": "AAAAABBBBB1",
              "title": { "runs": [ { "text": "First Clip" } ] }
            } } } },
            { "richItemRenderer": { "content": { "reelItemRenderer": {
              "videoId": "AAAAABBBBB2",
              "accessibilityText": {
                "accessibilityData": {
                  "label": "Second Clip, 1,234 views - play Short"
                }
              }
            } } } }
            ] } } } }
          ] } }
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

    func testWatchPlaylistFixtureExcludesRecommendations() throws {
        let html = #"<script>var ytInitialData = {"contents":{"twoColumnWatchNextResults":{"playlist":{"playlist":{"contents":[{"playlistPanelVideoRenderer":{"videoId":"AAAAABBBBB1","title":{"simpleText":"Selected playlist member"}}}]}},"secondaryResults":{"secondaryResults":{"results":[{"compactVideoRenderer":{"videoId":"AAAAABBBBB2","title":{"simpleText":"Unrelated recommendation"}}}]}}}}};</script>"#

        let entries = fetcher.extractVideoEntries(
            fromHTML: html,
            sourceURL: try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=AAAAABBBBB1&list=PL123"))
        )

        XCTAssertEqual(entries, [.init(id: "AAAAABBBBB1", title: "Selected playlist member")])
    }

    func testUnrecognizedListStructureDoesNotFallBackToWholePageIDs() throws {
        let html = #"<script>var ytInitialData = {"contents":[{"videoId":"AAAAABBBBB1","title":{"simpleText":"Unscoped"}}]};</script>"#
        XCTAssertTrue(fetcher.extractVideoEntries(
            fromHTML: html,
            sourceURL: try XCTUnwrap(URL(string: "https://www.youtube.com/playlist?list=PL123"))
        ).isEmpty)
    }

    func testCatalogImportNormalizesWatchURLAndFollowsOnlySelectedContinuation() async throws {
        let initialData: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        ["tabRenderer": [
                            "selected": true,
                            "content": ["sectionListRenderer": ["contents": [
                                ["itemSectionRenderer": ["contents": [
                                    ["playlistVideoListRenderer": [
                                        "targetId": "playlist-target",
                                        "contents": [
                                            videoRenderer("AAAAABBBBB1", title: "Member", renderer: "playlistVideoRenderer"),
                                            continuation("GOOD")
                                        ]
                                    ]]
                                ]]],
                                ["shelfRenderer": ["content": [
                                    videoRenderer("AAAAABBBBB2", title: "Recommendation", renderer: "videoRenderer"),
                                    continuation("BAD")
                                ]]]
                            ]]]
                        ]],
                        ["tabRenderer": [
                            "selected": false,
                            "content": ["playlistVideoListRenderer": ["contents": [
                                videoRenderer("AAAAABBBBB2", title: "Other tab", renderer: "playlistVideoRenderer"),
                                continuation("OTHER_TAB")
                            ]]]
                        ]]
                    ]
                ]
            ]
        ]
        let html = """
        <script>{"INNERTUBE_API_KEY":"fixture-key","INNERTUBE_CONTEXT_CLIENT_VERSION":"fixture-version"}</script>
        <script>var ytInitialData = \(String(decoding: try JSONSerialization.data(withJSONObject: initialData), as: UTF8.self));</script>
        """
        let page: [String: Any] = [
            "onResponseReceivedActions": [
                ["appendContinuationItemsAction": [
                    "targetId": "playlist-target",
                    "continuationItems": [videoRenderer("AAAAABBBBB3", title: "Next member", renderer: "playlistVideoRenderer")]
                ]],
                ["appendContinuationItemsAction": [
                    "targetId": "recommendations",
                    "continuationItems": [
                        videoRenderer("AAAAABBBBB2", title: "Unrelated", renderer: "videoRenderer"),
                        continuation("WRONG_PAGE")
                    ]
                ]]
            ]
        ]
        var requests: [URLRequest] = []
        let fetcher = YouTubeCatalogFetcher { request in
            requests.append(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if request.httpMethod == "POST" {
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual(body["continuation"] as? String, "GOOD")
                return (try JSONSerialization.data(withJSONObject: page), response)
            }
            return (Data(html.utf8), response)
        }

        let entries = try await fetcher.videoEntries(from: "https://www.youtube.com/watch?v=AAAAABBBBB1&list=PL123")

        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.url?.absoluteString, "https://www.youtube.com/playlist?list=PL123")
        XCTAssertEqual(entries, [
            .init(id: "AAAAABBBBB1", title: "Member"),
            .init(id: "AAAAABBBBB3", title: "Next member")
        ])
    }

    func testDirectVideoTransportFailureIsNotAnEmptySuccessfulResult() async {
        let fetcher = YouTubeCatalogFetcher { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await fetcher.videoEntries(from: "AAAAABBBBB1")
            XCTFail("Expected the transport error")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testAmbiguousContinuationTargetsAreNotCombined() throws {
        let response: [String: Any] = [
            "onResponseReceivedActions": [
                ["appendContinuationItemsAction": [
                    "targetId": "playlist",
                    "continuationItems": [videoRenderer("AAAAABBBBB1", title: "Member", renderer: "playlistVideoRenderer")]
                ]],
                ["appendContinuationItemsAction": [
                    "targetId": "recommended",
                    "continuationItems": [
                        videoRenderer("AAAAABBBBB2", title: "Unrelated", renderer: "videoRenderer"),
                        continuation("UNRELATED")
                    ]
                ]]
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: response)
        XCTAssertTrue(fetcher.extractVideoEntries(fromJSONData: data).isEmpty)
        XCTAssertTrue(fetcher.extractContinuationTokens(fromJSONData: data).isEmpty)
        XCTAssertEqual(
            fetcher.extractVideoEntries(fromJSONData: data, targetID: "playlist"),
            [.init(id: "AAAAABBBBB1", title: "Member")]
        )
        XCTAssertTrue(fetcher.extractContinuationTokens(fromJSONData: data, targetID: "playlist").isEmpty)
    }

    private func videoRenderer(_ id: String, title: String, renderer: String) -> [String: Any] {
        [renderer: ["videoId": id, "title": ["simpleText": title]]]
    }

    private func continuation(_ token: String) -> [String: Any] {
        ["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": token]]]]
    }
}
