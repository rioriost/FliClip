import AVFoundation
import Combine
import Foundation
import Photos

struct PlaybackLifecycle {
    enum State: Equatable {
        case loading
        case ready
        case playing
        case failed(String)
        case stopped
    }

    enum Event {
        case ready
        case playing
        case failed(String)
        case stopped
    }

    enum Signal: Equatable {
        case started
        case failed(String)
    }

    private(set) var state: State = .loading
    private var didStart = false

    mutating func receive(_ event: Event) -> Signal? {
        if case .stopped = state { return nil }
        if case .failed = state { return nil }
        switch event {
        case .ready:
            if !didStart { state = .ready }
        case .playing:
            guard !didStart else { return nil }
            didStart = true
            state = .playing
            return .started
        case let .failed(message):
            state = .failed(message)
            return .failed(message)
        case .stopped:
            state = .stopped
        }
        return nil
    }
}

@MainActor
final class LocalVideoPlaybackController: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var errorMessage: String?

    private var lifecycle = PlaybackLifecycle()
    private var generation = UUID()
    private var itemObservation: NSKeyValueObservation?
    private var playbackObservation: NSKeyValueObservation?
    private var failureObserver: NSObjectProtocol?
    private var timeoutTask: Task<Void, Never>?
    private var photoRequest: PhotoVideoAssetRequest?
    private var scopedURL: URL?
    private var lease: ManagedVideoLease?
    private let mediaStore: ManagedVideoStore
    private let onStarted: () -> Void
    private let onFailed: (String) -> Void

    init(
        mediaStore: ManagedVideoStore? = nil,
        onStarted: @escaping () -> Void,
        onFailed: @escaping (String) -> Void
    ) {
        self.mediaStore = mediaStore ?? .shared
        self.onStarted = onStarted
        self.onFailed = onFailed
    }

    func load(_ source: VideoSource) async {
        stop()
        lifecycle = PlaybackLifecycle()
        errorMessage = nil
        let token = generation
        lease = mediaStore.retain(sources: [source])
        timeoutTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, self.generation == token else { return }
            self.receive(.failed(AppText.t(
                ja: "動画の読み込みがタイムアウトしました。",
                en: "The video took too long to start."
            )))
        }

        let item: AVPlayerItem
        switch source {
        case let .file(url, _):
            if url.startAccessingSecurityScopedResource() { scopedURL = url }
            item = AVPlayerItem(url: url)
        case let .photos(localIdentifier, _):
            let request = PhotoVideoAssetRequest()
            photoRequest = request
            let asset = await request.load(localIdentifier: localIdentifier)
            guard generation == token, !Task.isCancelled, lifecycle.state == .loading else { return }
            guard let asset else {
                receive(.failed(AppText.t(
                    ja: "写真ライブラリから動画を取得できませんでした。",
                    en: "Could not load the video from Photos."
                )))
                return
            }
            item = AVPlayerItem(asset: asset)
        case .youtube:
            return
        }
        guard generation == token, !Task.isCancelled else { return }
        attach(item)
    }

    func stop() {
        generation = UUID()
        _ = lifecycle.receive(.stopped)
        releasePlaybackResources()
        lease?.release()
        lease = nil
    }

    private func attach(_ item: AVPlayerItem) {
        let player = AVPlayer(playerItem: item)
        self.player = player
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.player?.currentItem === item else { return }
                switch item.status {
                case .readyToPlay:
                    self.receive(.ready)
                    self.checkPlaybackStarted()
                case .failed:
                    self.receive(.failed(item.error?.localizedDescription ?? AppText.t(
                        ja: "動画を再生できませんでした。", en: "Could not play the video."
                    )))
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }
        playbackObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self, self.player === player else { return }
                self.checkPlaybackStarted()
            }
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, self.player?.currentItem === item else { return }
                self.receive(.failed(error?.localizedDescription ?? AppText.t(
                    ja: "動画の再生が中断されました。", en: "Video playback failed."
                )))
            }
        }
        player.play()
    }

    private func checkPlaybackStarted() {
        guard player?.currentItem?.status == .readyToPlay,
              player?.timeControlStatus == .playing else { return }
        receive(.playing)
    }

    private func receive(_ event: PlaybackLifecycle.Event) {
        guard let signal = lifecycle.receive(event) else { return }
        timeoutTask?.cancel()
        timeoutTask = nil
        switch signal {
        case .started:
            onStarted()
        case let .failed(message):
            errorMessage = message
            releasePlaybackResources()
            onFailed(message)
        }
    }

    private func releasePlaybackResources() {
        timeoutTask?.cancel()
        timeoutTask = nil
        photoRequest?.cancel()
        photoRequest = nil
        itemObservation = nil
        playbackObservation = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        scopedURL?.stopAccessingSecurityScopedResource()
        scopedURL = nil
    }
}

@MainActor
private final class PhotoVideoAssetRequest {
    private var requestID: PHImageRequestID?
    private var continuation: CheckedContinuation<AVAsset?, Never>?

    func load(localIdentifier: String) async -> AVAsset? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled,
                      let asset = PHAsset.fetchAssets(
                        withLocalIdentifiers: [localIdentifier], options: nil
                      ).firstObject else {
                    continuation.resume(returning: nil)
                    return
                }
                self.continuation = continuation
                let options = PHVideoRequestOptions()
                options.deliveryMode = .automatic
                options.isNetworkAccessAllowed = true
                requestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] asset, _, _ in
                    Task { @MainActor in self?.finish(asset) }
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func cancel() {
        if let requestID { PHImageManager.default().cancelImageRequest(requestID) }
        finish(nil)
    }

    private func finish(_ asset: AVAsset?) {
        let pending = continuation
        continuation = nil
        requestID = nil
        pending?.resume(returning: asset)
    }
}
