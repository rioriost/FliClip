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
}

struct FullScreenPlaybackView: View {
    var request: PlaybackRequest
    var onClose: (PlaybackRequest.ID) -> Void
    var onPlaybackStarted: (PlaybackRequest.ID) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            player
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
    }

    @ViewBuilder
    private var player: some View {
        switch request.source {
        case let .youtube(id, _):
            YouTubePlayerView(videoID: id, allowsControls: request.isHistoryPlayback) {
                onPlaybackStarted(request.id)
            }
        case .photos, .file:
            LocalVideoPlayerView(source: request.source) {
                onPlaybackStarted(request.id)
            }
        }
    }
}

struct YouTubePlayerView: UIViewRepresentable {
    let videoID: String
    var allowsControls = false
    var onPlaybackStarted: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPlaybackStarted: onPlaybackStarted)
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
        webView.loadHTMLString(html, baseURL: URL(string: YouTubePlayerView.embedOrigin))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.evaluateJavaScript("if (window.player && window.player.stopVideo) { window.player.stopVideo(); }")
        uiView.stopLoading()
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
          <script src="https://www.youtube.com/iframe_api"></script>
          <script>
            var player;
            var didNotifyPlaybackStarted = false;

            function notifyPlaybackStarted() {
              if (didNotifyPlaybackStarted) { return; }
              didNotifyPlaybackStarted = true;
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.fliClipPlayback) {
                window.webkit.messageHandlers.fliClipPlayback.postMessage('started');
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
                  }
                }
              });
            }
          </script>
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
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private let onPlaybackStarted: () -> Void
        private var didNotifyPlaybackStarted = false

        init(onPlaybackStarted: @escaping () -> Void) {
            self.onPlaybackStarted = onPlaybackStarted
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "fliClipPlayback",
                  !didNotifyPlaybackStarted else {
                return
            }
            didNotifyPlaybackStarted = true
            DispatchQueue.main.async {
                self.onPlaybackStarted()
            }
        }
    }
}

struct LocalVideoPlayerView: View {
    let source: VideoSource
    var onPlaybackStarted: () -> Void = {}

    @State private var player: AVPlayer?
    @State private var errorMessage: String?
    @State private var scopedURL: URL?
    @State private var didNotifyPlaybackStarted = false

    var body: some View {
        Group {
            if let player {
                PlayerLayerView(player: player)
                    .onAppear {
                        player.seek(to: .zero)
                        player.play()
                        notifyPlaybackStarted()
                    }
                    .onDisappear {
                        player.pause()
                        if let scopedURL {
                            scopedURL.stopAccessingSecurityScopedResource()
                        }
                    }
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 34, weight: .semibold))
                    Text(AppText.t(ja: "再生できません", en: "Cannot Play"))
                        .font(.headline)
                    Text(errorMessage)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white)
                .padding()
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task {
            await loadPlayer()
        }
    }

    @MainActor
    private func loadPlayer() async {
        guard player == nil else {
            return
        }

        switch source {
        case let .file(url, _):
            if url.startAccessingSecurityScopedResource() {
                scopedURL = url
            }
            player = AVPlayer(url: url)
        case let .photos(localIdentifier, _):
            guard let asset = await requestAsset(localIdentifier: localIdentifier) else {
                errorMessage = AppText.t(ja: "写真ライブラリから動画を取得できませんでした。", en: "Could not load the video from Photos.")
                return
            }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        case .youtube:
            break
        }
    }

    private func notifyPlaybackStarted() {
        guard !didNotifyPlaybackStarted else {
            return
        }
        didNotifyPlaybackStarted = true
        onPlaybackStarted()
    }

    private func requestAsset(localIdentifier: String) async -> AVAsset? {
        await withCheckedContinuation { continuation in
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
            guard let phAsset = fetchResult.firstObject else {
                continuation.resume(returning: nil)
                return
            }

            let options = PHVideoRequestOptions()
            options.deliveryMode = .automatic
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestAVAsset(forVideo: phAsset, options: options) { asset, _, _ in
                continuation.resume(returning: asset)
            }
        }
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
