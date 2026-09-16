import Foundation
@testable import FliClip

@MainActor
final class MediaTestEnvironment {
    let root: URL
    let mediaStore: ManagedVideoStore
    let defaults: UserDefaults
    private let suiteName = "FliClipMediaTests.\(UUID().uuidString)"

    init() throws {
        root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FliClipMediaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        mediaStore = ManagedVideoStore(directory: root.appendingPathComponent("ImportedVideos", isDirectory: true))
        defaults = UserDefaults(suiteName: suiteName)!
    }

    func stagedVideo(_ content: String) throws -> URL {
        let url = root.appendingPathComponent("staged-\(UUID().uuidString).mov")
        try Data(content.utf8).write(to: url)
        return url
    }

    func managedVideo(_ name: String) throws -> URL {
        try FileManager.default.createDirectory(at: mediaStore.directory, withIntermediateDirectories: true)
        let url = mediaStore.directory.appendingPathComponent("photos-\(name).mov")
        try Data(name.utf8).write(to: url)
        return url
    }

    var managedFiles: [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: mediaStore.directory, includingPropertiesForKeys: nil
        )) ?? []
    }

    func cleanUp() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }
}
