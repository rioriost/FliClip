import AVFoundation
import AVKit
import Photos
import SwiftUI
import WebKit

struct PlaybackRequest: Identifiable {
    let id = UUID()
    let source: VideoSource
    var isHistoryPlayback = false
    var onlineSelection: OnlineCardSelection?
    private let mediaLease: ManagedVideoLease

    @MainActor
    init(
        source: VideoSource,
        isHistoryPlayback: Bool = false,
        onlineSelection: OnlineCardSelection? = nil,
        mediaStore: ManagedVideoStore? = nil
    ) {
        self.source = source
        self.isHistoryPlayback = isHistoryPlayback
        self.onlineSelection = onlineSelection
        mediaLease = (mediaStore ?? .shared).retain(sources: [source])
    }
}

struct FullScreenPlaybackView: View {
    var request: PlaybackRequest
    var onClose: (PlaybackRequest.ID) -> Void
    var onPlaybackStarted: (PlaybackRequest.ID) -> Void
    var onPlaybackFailed: (PlaybackRequest.ID, String) -> Void = { _, _ in }
    @State private var playbackError: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                if let playbackError {
                    PlaybackErrorView(message: playbackError)
                } else {
                    player.id(request.id)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)

            Button {
                onClose(request.id)
            } label: {
                ZStack {
                    Color.black.opacity(0.02)
                    Circle()
                        .fill(.black.opacity(0.54))
                        .frame(width: 52, height: 52)
                    Image(systemName: "xmark")
                        .font(.system(size: 24, weight: .bold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white.opacity(0.94))
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                }
                .frame(width: 64, height: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppText.t(ja: "閉じる", en: "Close"))
            .padding(.top, 54)
            .padding(.leading, 12)
            .zIndex(20)
        }
        .background(Color.black.ignoresSafeArea())
        .ignoresSafeArea()
        .onChange(of: request.id) { _ in playbackError = nil }
    }

    @ViewBuilder
    private var player: some View {
        switch request.source {
        case let .youtube(id, _):
            YouTubePlayerView(
                videoID: id,
                allowsControls: request.isHistoryPlayback,
                onPlaybackStarted: { onPlaybackStarted(request.id) },
                onPlaybackFailed: playbackFailed
            )
        case .photos, .file:
            LocalVideoPlayerView(
                source: request.source,
                onPlaybackStarted: { onPlaybackStarted(request.id) },
                onPlaybackFailed: playbackFailed
            )
        }
    }

    private func playbackFailed(_ message: String) {
        guard playbackError == nil else { return }
        playbackError = message
        onPlaybackFailed(request.id, message)
    }
}

struct YouTubePlayerView: UIViewRepresentable {
    let videoID: String
    var allowsControls = false
    var onPlaybackStarted: () -> Void = {}
    var onPlaybackFailed: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.add(context.coordinator, name: "fliClipPlayback")
        if #available(iOS 14.0, *) {
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.scrollView.isScrollEnabled = false
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        webView.navigationDelegate = context.coordinator
        context.coordinator.configure(
            videoID: videoID,
            allowsControls: allowsControls,
            onStarted: onPlaybackStarted,
            onFailed: onPlaybackFailed
        )
        webView.loadHTMLString(html, baseURL: URL(string: YouTubePlayerView.embedOrigin))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.configure(
            videoID: videoID,
            allowsControls: allowsControls,
            onStarted: onPlaybackStarted,
            onFailed: onPlaybackFailed
        ) {
            uiView.loadHTMLString(html, baseURL: URL(string: Self.embedOrigin))
        }
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.evaluateJavaScript("if (window.player && window.player.stopVideo) { window.player.stopVideo(); }")
        uiView.stopLoading()
        uiView.navigationDelegate = nil
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "fliClipPlayback")
    }

    private static let embedOrigin = "https://st.rio.fliclip"

    private var html: String {
        let escapedID = escapedAttribute(videoID)
        let escapedJSID = escapedJavaScriptString(videoID)
        let escapedOrigin = escapedJavaScriptString(Self.embedOrigin)
        let controls = allowsControls ? 1 : 0
        let disableKeyboard = allowsControls ? 0 : 1
        let fullscreen = allowsControls ? 1 : 0
        let shouldHideCaptions = allowsControls ? "false" : "true"

        return """
        <!doctype html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
          <meta name="referrer" content="strict-origin-when-cross-origin">
          <style>
            html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
            #player { position: fixed; inset: 0; width: 100%; height: 100%; border: 0; background: #000; }
          </style>
        </head>
        <body>
          <div id="player" data-video-id="\(escapedID)"></div>
          <script>
            var player;
            var didNotifyPlaybackStarted = false;

            function notifyPlaybackStarted() {
              if (didNotifyPlaybackStarted) { return; }
              didNotifyPlaybackStarted = true;
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fliClipPlayback) {
                window.webkit.messageHandlers.fliClipPlayback.postMessage({event: 'started', videoID: '\(escapedJSID)'});
              }
            }

            function notifyPlaybackFailed(message) {
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fliClipPlayback) {
                window.webkit.messageHandlers.fliClipPlayback.postMessage({
                  event: 'failed', videoID: '\(escapedJSID)', message: message
                });
              }
            }

            function applyGamePlaybackPrivacy() {
              if (!player) { return; }
              try { player.unloadModule('captions'); } catch (e) {}
              try { player.setOption('captions', 'track', {}); } catch (e) {}
              try { player.playVideo(); } catch (e) {}
            }

            function onYouTubeIframeAPIReady() {
              player = new YT.Player('player', {
                videoId: '\(escapedJSID)',
                playerVars: {
                  autoplay: 1,
                  playsinline: 1,
                  controls: \(controls),
                  disablekb: \(disableKeyboard),
                  fs: \(fullscreen),
                  rel: 0,
                  iv_load_policy: 3,
                  cc_load_policy: 0,
                  modestbranding: 1,
                  start: 0,
                  origin: '\(escapedOrigin)',
                  widget_referrer: '\(escapedOrigin)'
                },
                events: {
                  onReady: function(event) {
                    if (\(shouldHideCaptions)) {
                      applyGamePlaybackPrivacy();
                      setTimeout(applyGamePlaybackPrivacy, 500);
                      setTimeout(applyGamePlaybackPrivacy, 1200);
                    } else {
                      try { event.target.playVideo(); } catch (e) {}
                    }
                  },
                  onStateChange: function(event) {
                    if (event.data === YT.PlayerState.PLAYING) {
                      notifyPlaybackStarted();
                    }
                  },
                  onError: function(event) {
                    notifyPlaybackFailed('YouTube error ' + event.data);
                  },
                  onAutoplayBlocked: function() {
                    notifyPlaybackFailed('YouTube autoplay was blocked.');
                  }
                }
              });
            }
          </script>
          <script src="https://www.youtube.com/iframe_api" onerror="notifyPlaybackFailed('Could not load the YouTube player.');"></script>
        </body>
        </html>
        """
    }

    private func escapedAttribute(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
    }

    private func escapedJavaScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "<", with: "\\u003C")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        private var onStarted: () -> Void = {}
        private var onFailed: (String) -> Void = { _ in }
        private var lifecycle = PlaybackLifecycle()
        private var timeoutTask: Task<Void, Never>?
        private var videoID: String?
        private var allowsControls = false

        @discardableResult
        func configure(
            videoID: String,
            allowsControls: Bool,
            onStarted: @escaping () -> Void,
            onFailed: @escaping (String) -> Void
        ) -> Bool {
            self.onStarted = onStarted
            self.onFailed = onFailed
            guard self.videoID != videoID || self.allowsControls != allowsControls else { return false }
            stop()
            self.videoID = videoID
            self.allowsControls = allowsControls
            lifecycle = PlaybackLifecycle()
            timeoutTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                self?.receive(.failed(AppText.t(
                    ja: "YouTube動画の読み込みがタイムアウトしました。",
                    en: "The YouTube video took too long to start."
                )))
            }
            return true
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "fliClipPlayback",
                  message.frameInfo.isMainFrame,
                  let body = message.body as? [String: Any],
                  body["videoID"] as? String == videoID else { return }
            if body["event"] as? String == "started" {
                receive(.playing)
            } else if body["event"] as? String == "failed" {
                receive(.failed(AppText.t(
                    ja: "YouTube動画を再生できませんでした。",
                    en: "Could not play the YouTube video."
                ) + "\n" + String((body["message"] as? String ?? "").prefix(200))))
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            navigationFailed(error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            navigationFailed(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            receive(.failed(AppText.t(ja: "YouTubeプレーヤーが終了しました。", en: "The YouTube player stopped unexpectedly.")))
        }

        func stop() {
            timeoutTask?.cancel()
            timeoutTask = nil
            _ = lifecycle.receive(.stopped)
        }

        private func navigationFailed(_ error: Error) {
            guard (error as? URLError)?.code != .cancelled else { return }
            receive(.failed(error.localizedDescription))
        }

        private func receive(_ event: PlaybackLifecycle.Event) {
            guard let signal = lifecycle.receive(event) else { return }
            timeoutTask?.cancel()
            timeoutTask = nil
            switch signal {
            case .started:
                onStarted()
            case let .failed(message):
                onFailed(message)
            }
        }
    }
}

struct LocalVideoPlayerView: View {
    let source: VideoSource
    @StateObject private var controller: LocalVideoPlaybackController

    init(
        source: VideoSource,
        onPlaybackStarted: @escaping () -> Void = {},
        onPlaybackFailed: @escaping (String) -> Void = { _ in }
    ) {
        self.source = source
        _controller = StateObject(wrappedValue: LocalVideoPlaybackController(
            onStarted: onPlaybackStarted,
            onFailed: onPlaybackFailed
        ))
    }

    var body: some View {
        Group {
            if let errorMessage = controller.errorMessage {
                PlaybackErrorView(message: errorMessage)
            } else if let player = controller.player {
                PlayerLayerView(player: player)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: source.id) {
            await controller.load(source)
        }
        .onDisappear { controller.stop() }
    }
}

private struct PlaybackErrorView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34, weight: .semibold))
            Text(AppText.t(ja: "再生できません", en: "Cannot Play"))
                .font(.headline)
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding()
    }
}

private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerContainer {
        let view = PlayerLayerContainer()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainer, context: Context) {
        uiView.playerLayer.player = player
    }
}

private final class PlayerLayerContainer: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}
