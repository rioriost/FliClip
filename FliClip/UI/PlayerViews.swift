import AVFoundation
import AVKit
import Photos
import SwiftUI
import WebKit

struct PlaybackRequest: Identifiable {
    let id = UUID()
    let source: VideoSource
    var isHistoryPlayback = false
}

struct FullScreenPlaybackView: View {
    var request: PlaybackRequest
    var duration: TimeInterval?
    var onClose: () -> Void

    @State private var hasScheduledClose = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            player
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)

            Button {
                onClose()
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
        .task {
            guard !hasScheduledClose else {
                return
            }
            guard let duration else {
                return
            }
            hasScheduledClose = true
            try? await Task.sleep(for: .seconds(duration))
            onClose()
        }
    }

    @ViewBuilder
    private var player: some View {
        switch request.source {
        case let .youtube(id, _):
            YouTubePlayerView(videoID: id, allowsControls: request.isHistoryPlayback)
        case .photos, .file:
            LocalVideoPlayerView(source: request.source)
        }
    }
}

struct YouTubePlayerView: UIViewRepresentable {
    let videoID: String
    var allowsControls = false

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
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

    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) {
        uiView.evaluateJavaScript("document.getElementById('player')?.contentWindow?.postMessage('{\"event\":\"command\",\"func\":\"stopVideo\",\"args\":\"\"}', 'https://www.youtube.com');")
        uiView.stopLoading()
    }

    private static let embedOrigin = "https://st.rio.fliclip"

    private var html: String {
        let escapedID = escapedAttribute(videoID)
        let encodedOrigin = Self.embedOrigin.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? Self.embedOrigin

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
          <iframe
            id="player"
            src="https://www.youtube.com/embed/\(escapedID)?autoplay=1&playsinline=1&controls=\(allowsControls ? 1 : 0)&disablekb=\(allowsControls ? 0 : 1)&fs=\(allowsControls ? 1 : 0)&rel=0&iv_load_policy=3&cc_load_policy=0&modestbranding=1&start=0&enablejsapi=1&origin=\(encodedOrigin)&widget_referrer=\(encodedOrigin)"
            title=""
            allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
            referrerpolicy="strict-origin-when-cross-origin"
            allowfullscreen>
          </iframe>
          <script>
            function postCommand(func, args) {
              var player = document.getElementById('player');
              player.contentWindow.postMessage(JSON.stringify({
                event: 'command',
                func: func,
                args: args || []
              }), 'https://www.youtube.com');
            }
            function applyGamePlaybackPrivacy() {
              postCommand('unloadModule', ['captions']);
              postCommand('setOption', ['captions', 'track', {}]);
              postCommand('playVideo', []);
            }
            window.addEventListener('load', function() {
              if (\(allowsControls ? "false" : "true")) {
                applyGamePlaybackPrivacy();
                setTimeout(applyGamePlaybackPrivacy, 500);
                setTimeout(applyGamePlaybackPrivacy, 1200);
              }
            });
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
}

struct LocalVideoPlayerView: View {
    let source: VideoSource

    @State private var player: AVPlayer?
    @State private var errorMessage: String?
    @State private var scopedURL: URL?

    var body: some View {
        Group {
            if let player {
                PlayerLayerView(player: player)
                    .onAppear {
                        player.seek(to: .zero)
                        player.play()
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
