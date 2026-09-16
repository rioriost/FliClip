import Foundation

enum ManagedVideoLocation {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ImportedVideos", isDirectory: true)
    }

    static func isValidFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\\")
    }

    static func fileName(for url: URL, directory: URL) -> String? {
        guard url.isFileURL,
              url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              isValidFileName(url.lastPathComponent) else {
            return nil
        }
        return url.lastPathComponent
    }

    static func legacyFileName(for url: URL) -> String? {
        guard url.isFileURL,
              Array(url.deletingLastPathComponent().pathComponents.suffix(3))
                == ["Library", "Application Support", "ImportedVideos"],
              url.lastPathComponent.hasPrefix("photos-"),
              isValidFileName(url.lastPathComponent) else {
            return nil
        }
        return url.lastPathComponent
    }

    static func resolve(_ name: String, directory: URL) -> URL {
        directory.appendingPathComponent(isValidFileName(name) ? name : "unavailable-managed-video")
    }
}

@MainActor
final class ManagedVideoStore {
    static let shared = ManagedVideoStore(directory: ManagedVideoLocation.directory)

    let directory: URL
    private let fileManager: FileManager
    private var references: [String: Set<String>] = [:]
    private var imports: [UUID: Set<String>] = [:]
    private var hasRestoredHistory = false

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    func setReferences(owner: String, sources: [VideoSource]) {
        references[owner] = Set(sources.compactMap { source in
            guard case let .file(url, _) = source else { return nil }
            return ManagedVideoLocation.fileName(for: url, directory: directory)
        })
        collectUnreferencedVideos()
    }

    func clearReferences(owner: String) {
        references.removeValue(forKey: owner)
        collectUnreferencedVideos()
    }

    func finishRestoringHistory() {
        hasRestoredHistory = true
        collectUnreferencedVideos()
    }

    func importVideo(from sourceURL: URL, transaction: UUID) throws -> URL {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileExtension = sourceURL.pathExtension.isEmpty ? "mov" : sourceURL.pathExtension
        let name = "photos-\(UUID().uuidString).\(fileExtension)"
        let destination = directory.appendingPathComponent(name)
        do {
            try fileManager.copyItem(at: sourceURL, to: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
        imports[transaction, default: []].insert(name)
        return destination
    }

    func endImport(_ transaction: UUID) {
        let createdFiles = imports.removeValue(forKey: transaction) ?? []
        removeUnreferenced(createdFiles)
        collectUnreferencedVideos()
    }

    func retain(sources: [VideoSource]) -> ManagedVideoLease {
        ManagedVideoLease(store: self, sources: sources)
    }

    private var retainedFileNames: Set<String> {
        references.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            .union(imports.values.reduce(into: Set<String>()) { $0.formUnion($1) })
    }

    private func collectUnreferencedVideos() {
        // Do not collect restored files before persistent history has registered its references.
        guard hasRestoredHistory,
              let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: .skipsHiddenFiles
              ) else {
            return
        }
        let names = files.filter {
            $0.lastPathComponent.hasPrefix("photos-")
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.map(\.lastPathComponent)
        removeUnreferenced(Set(names))
    }

    private func removeUnreferenced(_ names: Set<String>) {
        let retained = retainedFileNames
        for name in names where !retained.contains(name) {
            try? fileManager.removeItem(at: ManagedVideoLocation.resolve(name, directory: directory))
        }
    }
}

@MainActor
final class ManagedVideoLease {
    private let store: ManagedVideoStore
    private let owner = "lease:\(UUID().uuidString)"
    private var isReleased = false

    init(store: ManagedVideoStore, sources: [VideoSource]) {
        self.store = store
        store.setReferences(owner: owner, sources: sources)
    }

    func release() {
        guard !isReleased else { return }
        isReleased = true
        store.clearReferences(owner: owner)
    }

    deinit {
        let store = store
        let owner = owner
        Task { @MainActor in
            store.clearReferences(owner: owner)
        }
    }
}
