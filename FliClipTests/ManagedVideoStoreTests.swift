import XCTest
@testable import FliClip

@MainActor
final class ManagedVideoStoreTests: XCTestCase {
    private var environment: MediaTestEnvironment!

    override func setUpWithError() throws {
        environment = try MediaTestEnvironment()
    }

    override func tearDown() {
        environment.cleanUp()
        environment = nil
        super.tearDown()
    }

    func testRestoredFilesAreNotCollectedBeforeHistoryRegistersReferences() throws {
        let retained = try environment.managedVideo("retained")
        let orphan = try environment.managedVideo("orphan")
        environment.mediaStore.setReferences(owner: "selection", sources: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: orphan.path))
        environment.mediaStore.setReferences(owner: "history", sources: [.file(url: retained, title: "Retained")])
        environment.mediaStore.finishRestoringHistory()
        XCTAssertTrue(FileManager.default.fileExists(atPath: retained.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    func testInFlightCopiesSurviveCollectionAndRollbackWithoutHistoryInitialization() throws {
        let staged = try environment.stagedVideo("video")
        let transaction = UUID()
        let copied = try environment.mediaStore.importVideo(from: staged, transaction: transaction)
        environment.mediaStore.setReferences(owner: "selection", sources: [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.path))
        environment.mediaStore.endImport(transaction)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
    }

    func testCommittedImportIsRetainedUntilAllOwnersReleaseIt() throws {
        environment.mediaStore.finishRestoringHistory()
        let transaction = UUID()
        let staged = try environment.stagedVideo("video")
        let copied = try environment.mediaStore.importVideo(from: staged, transaction: transaction)
        let sources: [VideoSource] = [.file(url: copied, title: "Clip")]
        environment.mediaStore.setReferences(owner: "selection", sources: sources)
        environment.mediaStore.setReferences(owner: "active-game", sources: sources)
        let playback = environment.mediaStore.retain(sources: sources)
        environment.mediaStore.endImport(transaction)
        environment.mediaStore.clearReferences(owner: "selection")
        environment.mediaStore.clearReferences(owner: "active-game")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copied.path))
        playback.release()
        playback.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copied.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
    }

    func testSelectionReplacementDoesNotDeleteCurrentGameSource() async throws {
        environment.mediaStore.finishRestoringHistory()
        let library = VideoLibrary(mediaStore: environment.mediaStore)
        let first = try environment.stagedVideo("first")
        await library.addPhotoRequests([.init { PickedPhotoVideo(temporaryURL: first) }], requiredCount: 1)
        environment.mediaStore.setReferences(owner: "active-game", sources: library.sources)
        let second = try environment.stagedVideo("second")
        await library.addPhotoRequests([.init { PickedPhotoVideo(temporaryURL: second) }], requiredCount: 1)
        XCTAssertEqual(environment.managedFiles.count, 2)
        environment.mediaStore.clearReferences(owner: "active-game")
        XCTAssertEqual(environment.managedFiles.count, 1)
        library.invalidateImports(clearSelection: true)
        XCTAssertTrue(environment.managedFiles.isEmpty)
    }

    func testPlaybackRequestRetainsVideoBeforePlayerViewIsPresented() throws {
        let history = QuestionHistoryStore(defaults: environment.defaults, mediaStore: environment.mediaStore)
        let file = try environment.managedVideo("history")
        let source = VideoSource.file(url: file, title: "History")
        _ = history.recordGame(sources: [source])
        let request = PlaybackRequest(source: source, isHistoryPlayback: true, mediaStore: environment.mediaStore)

        history.clear()

        withExtendedLifetime(request) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testInvalidManagedReferenceCannotEscapeDirectory() {
        let escaped = ManagedVideoLocation.resolve("../external.mov", directory: environment.mediaStore.directory)
        XCTAssertEqual(escaped.deletingLastPathComponent(), environment.mediaStore.directory)
        XCTAssertFalse(ManagedVideoLocation.isValidFileName("../external.mov"))
    }

    func testManagedRootAcceptsEquivalentDirectoryURLWithoutTrailingSlash() {
        let directory = URL(fileURLWithPath: environment.mediaStore.directory.path, isDirectory: false)
        let file = directory.appendingPathComponent("photos-clip.mov")
        XCTAssertEqual(ManagedVideoLocation.fileName(for: file, directory: directory), "photos-clip.mov")
    }

    func testTransferredFileIsRemovedWhenItsTransferValueIsDiscarded() throws {
        let file = try environment.stagedVideo("staged")
        do {
            let transfer = PickedPhotoVideo(temporaryURL: file)
            XCTAssertEqual(transfer.temporaryURL, file)
            withExtendedLifetime(transfer) {}
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
