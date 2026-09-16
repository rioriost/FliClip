import XCTest
import WebKit
@testable import FliClip

final class PlaybackLifecycleTests: XCTestCase {
    func testReadyAloneDoesNotReportPlaybackStarted() {
        var lifecycle = PlaybackLifecycle()
        XCTAssertNil(lifecycle.receive(.ready))
        XCTAssertEqual(lifecycle.state, .ready)
        XCTAssertEqual(lifecycle.receive(.playing), .started)
        XCTAssertNil(lifecycle.receive(.playing))
        XCTAssertNil(lifecycle.receive(.ready))
        XCTAssertEqual(lifecycle.state, .playing)
    }

    func testFailedAssetNeverReportsSuccessEvenIfPlayingArrivesLate() {
        var lifecycle = PlaybackLifecycle()
        XCTAssertEqual(lifecycle.receive(.failed("Missing video")), .failed("Missing video"))
        XCTAssertNil(lifecycle.receive(.playing))
        XCTAssertNil(lifecycle.receive(.ready))
        XCTAssertNil(lifecycle.receive(.failed("Duplicate error")))
    }

    func testFailureAfterStartingIsReportedOnce() {
        var lifecycle = PlaybackLifecycle()
        XCTAssertEqual(lifecycle.receive(.playing), .started)
        XCTAssertEqual(lifecycle.receive(.failed("Decode failure")), .failed("Decode failure"))
        XCTAssertNil(lifecycle.receive(.failed("Decode failure")))
    }

    func testDismissedPlayerIgnoresLateStartAndFailureCallbacks() {
        var lifecycle = PlaybackLifecycle()
        XCTAssertNil(lifecycle.receive(.stopped))
        XCTAssertNil(lifecycle.receive(.playing))
        XCTAssertNil(lifecycle.receive(.failed("Late error")))
        XCTAssertEqual(lifecycle.state, .stopped)
    }

    @MainActor
    func testMissingLocalFileReportsFailureWithoutStartingPlayback() async throws {
        let environment = try MediaTestEnvironment()
        defer { environment.cleanUp() }
        await assertLocalPlaybackFails(
            url: environment.root.appendingPathComponent("missing.mov"),
            environment: environment
        )
    }

    @MainActor
    func testCorruptLocalFileReportsFailureWithoutStartingPlayback() async throws {
        let environment = try MediaTestEnvironment()
        defer { environment.cleanUp() }
        await assertLocalPlaybackFails(url: try environment.stagedVideo("not a video"), environment: environment)
    }

    @MainActor
    func testYouTubeNavigationFailureUsesFailureCallbackAndIgnoresLateErrors() {
        var starts = 0
        var failures: [String] = []
        let coordinator = YouTubePlayerView.Coordinator()
        coordinator.configure(
            videoID: "AAAAABBBBB1",
            allowsControls: false,
            onStarted: { starts += 1 },
            onFailed: { failures.append($0) }
        )
        let webView = WKWebView()
        coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: URLError(.notConnectedToInternet))
        coordinator.webViewWebContentProcessDidTerminate(webView)
        coordinator.stop()
        coordinator.webView(webView, didFail: nil, withError: URLError(.timedOut))
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(failures.count, 1)
    }

    @MainActor
    private func assertLocalPlaybackFails(url: URL, environment: MediaTestEnvironment) async {
        let failed = expectation(description: "Playback failed")
        var starts = 0
        let controller = LocalVideoPlaybackController(
            mediaStore: environment.mediaStore,
            onStarted: { starts += 1 },
            onFailed: { _ in failed.fulfill() }
        )
        defer { controller.stop() }
        await controller.load(.file(url: url, title: "Invalid"))
        await fulfillment(of: [failed], timeout: 10)
        XCTAssertEqual(starts, 0)
        XCTAssertNotNil(controller.errorMessage)
        XCTAssertNil(controller.player)
    }
}
