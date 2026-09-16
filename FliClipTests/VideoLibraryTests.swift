import XCTest
@testable import FliClip

@MainActor
final class VideoLibraryTests: XCTestCase {
    private var environment: MediaTestEnvironment!

    override func setUpWithError() throws {
        environment = try MediaTestEnvironment()
        environment.mediaStore.finishRestoringHistory()
    }

    override func tearDown() {
        environment.cleanUp()
        environment = nil
        super.tearDown()
    }

    func testEmptyYouTubeInputDoesNothing() async {
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        library.youtubeInput = "   \n"

        await library.addYouTubeEntries(targetPairCount: 6)

        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertNil(library.youtubeImportStatus)
        XCTAssertFalse(library.isImportingYouTube)
    }

    func testInvalidYouTubeInputHasLanguageIndependentStateWithoutNetwork() async {
        let library = VideoLibrary(mediaStore: environment.mediaStore) { _ in
            XCTFail("Invalid input must not reach the loader")
            return []
        }
        library.youtubeInput = "not a url with spaces"

        await library.addYouTubeEntries(targetPairCount: 6)

        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertEqual(library.youtubeState, .invalidInput)
        XCTAssertEqual(library.youtubeImportStatus, AppText.t(
            ja: "対応するYouTube URLまたは動画IDを入力してください。",
            en: "Enter a supported YouTube URL or video ID."
        ))
        XCTAssertFalse(library.isImportingYouTube)
    }

    func testImportMessagesDistinguishInvalidInputNetworkFailureAndEmptyResultInBothLanguages() {
        for japanese in [true, false] {
            let messages = [VideoImportState.invalidInput, .failed, .empty]
                .compactMap { $0.message(isYouTube: true, japanese: japanese) }
            XCTAssertEqual(Set(messages).count, 3)
        }
        XCTAssertEqual(
            VideoImportState.invalidInput.message(isYouTube: true, japanese: false),
            "Enter a supported YouTube URL or video ID."
        )
    }

    func testNetworkFailureAndEmptyResultsAreDifferentStates() async {
        let failed = VideoLibrary(mediaStore: environment.mediaStore) { _ in throw URLError(.notConnectedToInternet) }
        failed.youtubeInput = "AAAAABBBBB1"
        await failed.addYouTubeEntries(targetPairCount: 1)
        XCTAssertEqual(failed.youtubeState, .failed)
        let empty = VideoLibrary(mediaStore: environment.mediaStore) { _ in [] }
        empty.youtubeInput = "AAAAABBBBB1"
        await empty.addYouTubeEntries(targetPairCount: 1)
        XCTAssertEqual(empty.youtubeState, .empty)
    }

    func testOlderYouTubeResultCannotOverwriteNewerSelectionOrStatus() async {
        let started = expectation(description: "First import started")
        var pending: CheckedContinuation<[YouTubeCatalogEntry], Error>?
        let library = VideoLibrary(mediaStore: environment.mediaStore) { input in
            if input == "AAAAABBBBB1" {
                return try await withCheckedThrowingContinuation {
                    pending = $0
                    started.fulfill()
                }
            }
            return [.init(id: input, title: "Latest")]
        }
        library.youtubeInput = "AAAAABBBBB1"
        let oldImport = Task { await library.addYouTubeEntries(targetPairCount: 1) }
        await fulfillment(of: [started], timeout: 2)
        library.youtubeInput = "AAAAABBBBB2"
        await library.addYouTubeEntries(targetPairCount: 1)
        let latestState = library.youtubeState
        pending?.resume(returning: [.init(id: "AAAAABBBBB1", title: "Old")])
        await oldImport.value
        XCTAssertEqual(library.sources.map(\.id), ["youtube:AAAAABBBBB2"])
        XCTAssertEqual(library.youtubeState, latestState)
        XCTAssertFalse(library.isImportingYouTube)
    }

    func testOlderPhotosResultCannotOverwriteNewerSelectionAndCleansStagingFile() async throws {
        let started = expectation(description: "First Photos import started")
        var pending: CheckedContinuation<PickedPhotoVideo, Error>?
        let oldFile = try environment.stagedVideo("old")
        let latestFile = try environment.stagedVideo("latest")
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        let oldImport = Task {
            await library.addPhotoRequests([.init {
                try await withCheckedThrowingContinuation {
                    pending = $0
                    started.fulfill()
                }
            }], requiredCount: 1)
        }
        await fulfillment(of: [started], timeout: 2)
        await library.addPhotoRequests([.init { PickedPhotoVideo(temporaryURL: latestFile) }], requiredCount: 1)
        let latestSources = library.sources
        let latestState = library.localState
        pending?.resume(returning: PickedPhotoVideo(temporaryURL: oldFile))
        await oldImport.value
        XCTAssertEqual(library.sources, latestSources)
        XCTAssertEqual(library.localState, latestState)
        XCTAssertEqual(environment.managedFiles.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: latestFile.path))
        XCTAssertEqual(try Data(contentsOf: environment.managedFiles[0]), Data("latest".utf8))
    }

    func testPhotosSelectionSupersedesPendingYouTubeImport() async throws {
        let started = expectation(description: "YouTube started")
        var pending: CheckedContinuation<[YouTubeCatalogEntry], Error>?
        let library = VideoLibrary(mediaStore: environment.mediaStore) { _ in
            try await withCheckedThrowingContinuation {
                pending = $0
                started.fulfill()
            }
        }
        library.youtubeInput = "https://www.youtube.com/playlist?list=PL123"
        let oldImport = Task { await library.addYouTubeEntries(targetPairCount: 1) }
        await fulfillment(of: [started], timeout: 2)
        let file = try environment.stagedVideo("photos")
        await library.addPhotoRequests([.init { PickedPhotoVideo(temporaryURL: file) }], requiredCount: 1)
        let selection = library.sources
        pending?.resume(returning: [.init(id: "AAAAABBBBB1", title: "Old")])
        await oldImport.value
        XCTAssertEqual(library.sources, selection)
        XCTAssertEqual(library.youtubeState, .idle)
        XCTAssertEqual(library.localState, .completed(total: 1, selected: 1, replaced: true))
    }

    func testYouTubeSelectionSupersedesPendingPhotosImport() async throws {
        let started = expectation(description: "Photos started")
        var pending: CheckedContinuation<PickedPhotoVideo, Error>?
        let library = VideoLibrary(mediaStore: environment.mediaStore) { _ in [.init(id: "AAAAABBBBB1", title: "Latest")] }
        let oldImport = Task {
            await library.addPhotoRequests([.init {
                try await withCheckedThrowingContinuation {
                    pending = $0
                    started.fulfill()
                }
            }], requiredCount: 1)
        }
        await fulfillment(of: [started], timeout: 2)
        library.youtubeInput = "AAAAABBBBB1"
        await library.addYouTubeEntries(targetPairCount: 1)
        let file = try environment.stagedVideo("old")
        pending?.resume(returning: PickedPhotoVideo(temporaryURL: file))
        await oldImport.value
        XCTAssertEqual(library.sources.map(\.id), ["youtube:AAAAABBBBB1"])
        XCTAssertEqual(library.localState, .idle)
        XCTAssertTrue(environment.managedFiles.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testRequiredCountInvalidationRollsBackPartialImportAndPreservesIdleStatus() async throws {
        let started = expectation(description: "Second Photos request started")
        var pending: CheckedContinuation<PickedPhotoVideo, Error>?
        let firstFile = try environment.stagedVideo("first")
        let secondFile = try environment.stagedVideo("second")
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        let task = Task {
            await library.addPhotoRequests([
                .init { PickedPhotoVideo(temporaryURL: firstFile) },
                .init {
                    try await withCheckedThrowingContinuation {
                        pending = $0
                        started.fulfill()
                    }
                }
            ], requiredCount: 2)
        }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(environment.managedFiles.count, 1)
        library.invalidateImports(clearSelection: true)
        XCTAssertTrue(environment.managedFiles.isEmpty)
        pending?.resume(returning: PickedPhotoVideo(temporaryURL: secondFile))
        await task.value
        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertEqual(library.localState, .idle)
        XCTAssertTrue(environment.managedFiles.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondFile.path))
    }

    func testPhotoImportFailureRollsBackCopiesAndPreservesCommittedSelection() async throws {
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        let original = try environment.stagedVideo("original")
        await library.addPhotoRequests([.init { PickedPhotoVideo(temporaryURL: original) }], requiredCount: 1)
        let committed = library.sources
        let first = try environment.stagedVideo("partial")
        await library.addPhotoRequests([
            .init { PickedPhotoVideo(temporaryURL: first) },
            .init { throw CocoaError(.fileReadUnknown) }
        ], requiredCount: 2)
        XCTAssertEqual(library.sources, committed)
        XCTAssertEqual(library.localState, .failed)
        XCTAssertEqual(environment.managedFiles.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    }

    func testCancellingCallerTaskDoesNotPublishSuccessAndCleansLateTransfer() async throws {
        let started = expectation(description: "Import started")
        var pending: CheckedContinuation<PickedPhotoVideo, Error>?
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        let task = Task {
            await library.addPhotoRequests([.init {
                try await withCheckedThrowingContinuation {
                    pending = $0
                    started.fulfill()
                }
            }], requiredCount: 1)
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        let file = try environment.stagedVideo("cancelled")
        pending?.resume(returning: PickedPhotoVideo(temporaryURL: file))
        await task.value
        XCTAssertTrue(library.sources.isEmpty)
        XCTAssertEqual(library.localState, .idle)
        XCTAssertTrue(environment.managedFiles.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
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
