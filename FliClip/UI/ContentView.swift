import PhotosUI
import SwiftUI

private enum OpponentSetting: String, CaseIterable, Identifiable {
    case cpu
    case opponent1
    case opponent2
    case opponent3

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cpu:
            return "CPU"
        case .opponent1:
            return AppText.t(ja: "1人", en: "1")
        case .opponent2:
            return AppText.t(ja: "2人", en: "2")
        case .opponent3:
            return AppText.t(ja: "3人", en: "3")
        }
    }

    init(includeCPU: Bool, humanPlayerCount: Int) {
        if includeCPU {
            self = .cpu
        } else {
            switch humanPlayerCount {
            case 3:
                self = .opponent2
            case 4:
                self = .opponent3
            default:
                self = .opponent1
            }
        }
    }
}

@MainActor
private final class FliClipAppState: ObservableObject {
    let library: VideoLibrary
    let purchaseManager: PurchaseManager
    let gameCenter: GameCenterService
    let questionHistory: QuestionHistoryStore
    let game: GameSessionCoordinator

    init() {
        let questionHistory = QuestionHistoryStore()
        let library = VideoLibrary()
        let purchaseManager = PurchaseManager()
        let gameCenter = GameCenterService()
        self.library = library
        self.purchaseManager = purchaseManager
        self.gameCenter = gameCenter
        self.questionHistory = questionHistory
        game = GameSessionCoordinator(
            library: library,
            engine: MemoryGameEngine(),
            purchaseManager: purchaseManager,
            gameCenter: gameCenter,
            questionHistory: questionHistory
        )
    }
}

@MainActor
struct ContentView: View {
    @StateObject private var appState = FliClipAppState()

    var body: some View {
        FliClipRootView(
            game: appState.game,
            library: appState.library,
            purchaseManager: appState.purchaseManager,
            gameCenter: appState.gameCenter,
            questionHistory: appState.questionHistory
        )
    }
}

@MainActor
private struct FliClipRootView: View {
    @ObservedObject var game: GameSessionCoordinator
    @ObservedObject var library: VideoLibrary
    @ObservedObject var purchaseManager: PurchaseManager
    @ObservedObject var gameCenter: GameCenterService
    @ObservedObject var questionHistory: QuestionHistoryStore

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var photoImportTask: Task<Void, Never>?
    @State private var didRequestGameCenterAuthentication = false
    @State private var showSplash = true
    @FocusState private var isYouTubeFieldFocused: Bool

    var body: some View {
        ZStack {
            switch game.screen {
            case .home:
                homeView(allowsInteraction: true)
            case .game:
                GamePlayView(
                    engine: game.engine,
                    dealID: game.dealID,
                    awardFlight: game.awardFlight,
                    onlineStatus: game.onlineBoardStatus,
                    resultShareText: game.activeOnlineMatchID == nil ? nil : game.currentGameHistoryShareText,
                    disabled: game.isGameInputDisabled,
                    onTapCard: game.playCard,
                    onClose: game.closeGame
                )
            }

            if showSplash {
                SplashTransitionView(onComplete: {
                    showSplash = false
                }) {
                    homeView(allowsInteraction: false)
                }
                .ignoresSafeArea()
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .tint(FliClipTheme.brandPink)
        .fullScreenCover(item: $game.activePlayback, onDismiss: game.playbackDidDismiss) { request in
            FullScreenPlaybackView(
                request: request,
                onClose: game.closePlayback,
                onPlaybackStarted: game.playbackDidStart,
                onPlaybackFailed: game.playbackDidFail
            )
        }
        .sheet(isPresented: $game.isShowingOnlinePass) {
            OnlinePassSheet(purchaseManager: purchaseManager)
        }
        .alert("FliClip", isPresented: Binding(
            get: { game.errorMessage != nil },
            set: { if !$0 { game.errorMessage = nil } }
        )) {
            Button("OK") { game.errorMessage = nil }
        } message: {
            Text(game.errorMessage ?? "")
        }
        .onChange(of: selectedPhotoItems) { newItems in
            photoImportTask?.cancel()
            library.invalidateImports()
            guard !newItems.isEmpty else {
                return
            }
            let requiredCount = game.requiredVideoSourceCount
            photoImportTask = Task {
                await library.addPhotoItems(newItems, requiredCount: requiredCount)
            }
        }
        .onChange(of: game.cardCount) { _ in
            photoImportTask?.cancel()
            library.invalidateImports()
        }
        .onAppear {
            guard !didRequestGameCenterAuthentication else {
                return
            }
            didRequestGameCenterAuthentication = true
            gameCenter.authenticate()
        }
    }

    private func homeView(allowsInteraction: Bool) -> some View {
        HomeView(
            library: library,
            youtubeInput: $library.youtubeInput,
            selectedPhotoItems: $selectedPhotoItems,
            cardCount: $game.cardCount,
            humanPlayerCount: $game.humanPlayerCount,
            includeCPU: $game.includeCPU,
            cpuStrength: $game.cpuStrength,
            clipDuration: $game.clipDuration,
            purchaseManager: purchaseManager,
            gameCenter: gameCenter,
            questionHistory: questionHistory,
            isOnlineSessionActive: game.isOnlineSessionActive,
            onAddYouTube: {
                game.addYouTubeSources()
                isYouTubeFieldFocused = false
            },
            onStart: game.startGame,
            onInviteOnlineFriends: game.inviteOnlineFriends,
            onBeginOnlineSession: game.beginOnlineSession,
            onStartOnlineGame: game.startOnlineHostedGame,
            onEndOnlineSession: game.endOnlineSession,
            onShowOnlinePass: { game.isShowingOnlinePass = true },
            onPlayHistory: game.playHistoryEntry
        )
        .focused($isYouTubeFieldFocused)
        .allowsHitTesting(allowsInteraction)
    }
}

enum FliClipTheme {
    static let brandPink = Color(red: 255 / 255, green: 90 / 255, blue: 138 / 255)
    static let mintPop = Color(red: 69 / 255, green: 214 / 255, blue: 200 / 255)
    static let lemonSpark = Color(red: 255 / 255, green: 209 / 255, blue: 102 / 255)
    static let softLilac = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
    static let ink = Color(red: 43 / 255, green: 45 / 255, blue: 66 / 255)
    static let homeBackground = Color(red: 255 / 255, green: 241 / 255, blue: 246 / 255)
    static let cardSurface = Color.white
    static let boardGreen = Color(red: 189 / 255, green: 232 / 255, blue: 207 / 255)
    static let boardDeepGreen = Color(red: 63 / 255, green: 143 / 255, blue: 107 / 255)
}

private struct SplashTransitionView<Back: View>: View {
    var onComplete: () -> Void
    @ViewBuilder var back: () -> Back

    @State private var flipAngle = 0.0
    @State private var showingBack = false
    @State private var fading = false

    var body: some View {
        ZStack {
            SplashFront()
                .opacity(showingBack ? 0 : 1)
                .rotation3DEffect(.degrees(flipAngle), axis: (x: 0, y: 1, z: 0), perspective: 0.72)

            back()
                .opacity(showingBack ? 1 : 0)
                .rotation3DEffect(.degrees(flipAngle - 180), axis: (x: 0, y: 1, z: 0), perspective: 0.72)
        }
        .background(FliClipTheme.brandPink.ignoresSafeArea())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .clipped()
        .opacity(fading ? 0 : 1)
        .task {
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeIn(duration: 0.42)) {
                flipAngle = 90
            }
            try? await Task.sleep(for: .milliseconds(420))
            showingBack = true
            withAnimation(.easeOut(duration: 0.42)) {
                flipAngle = 180
            }
            try? await Task.sleep(for: .milliseconds(480))
            withAnimation(.easeOut(duration: 0.16)) {
                fading = true
            }
            try? await Task.sleep(for: .milliseconds(170))
            onComplete()
        }
    }
}

private struct SplashFront: View {
    var body: some View {
        ZStack {
            FliClipTheme.brandPink
                .ignoresSafeArea()

            Image("SplashLogo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 280)
                .shadow(color: FliClipTheme.ink.opacity(0.16), radius: 18, y: 10)
        }
    }
}

private struct HomeView: View {
    @ObservedObject var library: VideoLibrary
    @Binding var youtubeInput: String
    @Binding var selectedPhotoItems: [PhotosPickerItem]
    @Binding var cardCount: Int
    @Binding var humanPlayerCount: Int
    @Binding var includeCPU: Bool
    @Binding var cpuStrength: CPUStrength
    @Binding var clipDuration: Double
    @ObservedObject var purchaseManager: PurchaseManager
    @ObservedObject var gameCenter: GameCenterService
    @ObservedObject var questionHistory: QuestionHistoryStore
    var isOnlineSessionActive: Bool
    var onAddYouTube: () -> Void
    var onStart: () -> Void
    var onInviteOnlineFriends: () -> Void
    var onBeginOnlineSession: () -> Void
    var onStartOnlineGame: () -> Void
    var onEndOnlineSession: () -> Void
    var onShowOnlinePass: () -> Void
    var onPlayHistory: (QuestionHistoryEntry) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                GameControlsView(
                    cardCount: $cardCount,
                    humanPlayerCount: $humanPlayerCount,
                    includeCPU: $includeCPU,
                    cpuStrength: $cpuStrength,
                    clipDuration: $clipDuration,
                    isOpponentLocked: isOnlineSessionActive,
                    isConfigurationLocked: isConfigurationLocked
                )

                SourceComposerView(
                    youtubeInput: $youtubeInput,
                    requiredVideoCount: cardCount / 2,
                    isImportingYouTube: library.isImportingYouTube,
                    youtubeImportStatus: library.youtubeImportStatus,
                    localImportStatus: library.localImportStatus,
                    onAddYouTube: onAddYouTube,
                    selectedPhotoItems: $selectedPhotoItems,
                    isDisabled: isConfigurationLocked
                )

                Button(action: onStart) {
                    Label(AppText.t(ja: "ゲーム開始", en: "Start Game"), systemImage: "play.fill")
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.brandPink))
                .disabled(isStartButtonDisabled)

                OnlineBattlePanel(
                    purchaseManager: purchaseManager,
                    gameCenter: gameCenter,
                    isSessionActive: isOnlineSessionActive,
                    canStartOnlineGame: canStartOnlineGame,
                    onInviteFriends: onInviteOnlineFriends,
                    onBeginSession: onBeginOnlineSession,
                    onStartOnlineGame: onStartOnlineGame,
                    onEndSession: onEndOnlineSession,
                    onShowPaywall: onShowOnlinePass
                )

                QuestionHistoryPanel(
                    history: questionHistory,
                    onPlay: onPlayHistory
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .padding(.top, 0)
        }
        .background(FliClipTheme.homeBackground.ignoresSafeArea())
    }

    private var onlineEligibleSourceCount: Int {
        library.sources.filter { source in
            if case .youtube = source {
                return true
            }
            return false
        }.count
    }

    private var isStartButtonDisabled: Bool {
        if gameCenter.hasActiveMatch || isOnlineSessionActive {
            return true
        }
        return library.sources.count != cardCount / 2
    }

    private var isConfigurationLocked: Bool {
        isOnlineSessionActive && !gameCenter.isHost
    }

    private var canStartOnlineGame: Bool {
        library.sources.count == cardCount / 2 && onlineEligibleSourceCount == cardCount / 2
    }
}

private struct QuestionHistoryPanel: View {
    @ObservedObject var history: QuestionHistoryStore
    var onPlay: (QuestionHistoryEntry) -> Void

    @State private var page = 0

    private let pageSize = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(AppText.t(ja: "出題履歴", en: "Question History"))
                    .font(.headline)
                    .foregroundStyle(FliClipTheme.ink)

                Spacer()

                if totalEntries > 0 {
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                            history.clear()
                            page = 0
                        }
                    } label: {
                        Text(AppText.t(ja: "履歴消去", en: "Clear"))
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                    }
                    .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.softLilac))
                }
            }

            if totalEntries == 0 {
                Text(AppText.t(ja: "ゲームを遊ぶと、ここに出題された動画が新しい順で表示されます。", en: "Played videos will appear here, newest first."))
                    .font(.caption)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(history.entries(page: page, pageSize: pageSize)) { entry in
                        QuestionHistoryTile(entry: entry) {
                            onPlay(entry)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        page = max(0, page - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 44, height: 34)
                    }
                    .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
                    .disabled(page == 0)

                    Spacer()

                    Text("\(page + 1) / \(history.pageCount(pageSize: pageSize))")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(FliClipTheme.ink.opacity(0.54))

                    Spacer()

                    Button {
                        page = min(history.pageCount(pageSize: pageSize) - 1, page + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 44, height: 34)
                    }
                    .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
                    .disabled(page >= history.pageCount(pageSize: pageSize) - 1)
                }
            }
        }
        .padding(14)
        .background(FliClipTheme.cardSurface.opacity(0.70), in: RoundedRectangle(cornerRadius: 20))
        .onChange(of: history.sessions.count) { _ in
            page = 0
        }
        .onChange(of: totalEntries) { count in
            if count == 0 {
                page = 0
            } else {
                page = min(page, history.pageCount(pageSize: pageSize) - 1)
            }
        }
    }

    private var totalEntries: Int {
        history.sessions.flatMap(\.entries).count
    }

    private var columns: [GridItem] {
        [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
    }
}

private struct QuestionHistoryTile: View {
    var entry: QuestionHistoryEntry
    var onPlay: () -> Void

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(FliClipTheme.homeBackground)

                    if let thumbnailURL = entry.thumbnailURL {
                        AsyncImage(url: thumbnailURL) { phase in
                            switch phase {
                            case let .success(image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            case .failure:
                                placeholder
                            case .empty:
                                ProgressView()
                                    .tint(FliClipTheme.brandPink)
                            @unknown default:
                                placeholder
                            }
                        }
                    } else {
                        placeholder
                    }

                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, FliClipTheme.brandPink)
                        .shadow(color: FliClipTheme.ink.opacity(0.16), radius: 4, y: 2)
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(entry.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(FliClipTheme.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
            }
        }
        .buttonStyle(.plain)
    }

    private var placeholder: some View {
        ZStack {
            FliClipTheme.homeBackground
            Image(systemName: "play.rectangle.fill")
                .font(.title2)
                .foregroundStyle(FliClipTheme.softLilac)
        }
    }
}

private struct SourceComposerView: View {
    @Binding var youtubeInput: String
    var requiredVideoCount: Int
    var isImportingYouTube: Bool
    var youtubeImportStatus: String?
    var localImportStatus: String?
    var onAddYouTube: () -> Void
    @Binding var selectedPhotoItems: [PhotosPickerItem]
    var isDisabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppText.t(ja: "動画ソース", en: "Video Sources"))
                .font(.headline)
                .foregroundStyle(FliClipTheme.ink)

            Text(sourceStatusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(FliClipTheme.ink.opacity(0.64))

            TextField(AppText.t(ja: "YouTubeリストURL / Shorts URL / 動画ID", en: "YouTube list URL / Shorts URL / video ID"), text: $youtubeInput, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .lineLimit(2...4)
                .padding(12)
                .foregroundStyle(FliClipTheme.ink)
                .background(FliClipTheme.cardSurface, in: RoundedRectangle(cornerRadius: 12))
                .submitLabel(.done)
                .disabled(isDisabled)

            HStack(spacing: 8) {
                Button(action: onAddYouTube) {
                    if isImportingYouTube {
                        ProgressView()
                            .tint(.white)
                            .frame(height: 38)
                            .frame(maxWidth: .infinity)
                    } else {
                        SourceActionLabel(title: AppText.t(ja: "取得", en: "Load"), systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.brandPink))
                .disabled(isDisabled || isImportingYouTube || youtubeInput.trimmedForFliClip.isEmpty)

                PhotosPicker(selection: $selectedPhotoItems, matching: .videos) {
                    SourceActionLabel(title: AppText.t(ja: "写真", en: "Photos"), systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
                .disabled(isDisabled)
            }

            if let youtubeImportStatus {
                Text(youtubeImportStatus)
                    .font(.caption)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.62))
            }
        }
        .padding(14)
        .background(FliClipTheme.cardSurface.opacity(0.68), in: RoundedRectangle(cornerRadius: 20))
    }

    private var sourceStatusText: String {
        localImportStatus ?? AppText.t(
            ja: "\(requiredVideoCount)本の動画を選択してください。",
            en: "Select \(requiredVideoCount) videos."
        )
    }
}

private struct SourceActionLabel: View {
    var title: String
    var systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.callout.weight(.semibold))
        .frame(height: 38)
    }
}

private struct GameControlsView: View {
    @Binding var cardCount: Int
    @Binding var humanPlayerCount: Int
    @Binding var includeCPU: Bool
    @Binding var cpuStrength: CPUStrength
    @Binding var clipDuration: Double
    var isOpponentLocked: Bool
    var isConfigurationLocked: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(AppText.t(ja: "ゲーム設定", en: "Game Settings"))
                    .font(.headline)
                    .foregroundStyle(FliClipTheme.ink)
                Spacer()
            }

            SettingsRow(title: AppText.t(ja: "枚数", en: "Cards")) {
                Picker(AppText.t(ja: "枚数", en: "Cards"), selection: $cardCount) {
                    ForEach([12, 24, 48], id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isConfigurationLocked)
            }

            SettingsRow(title: AppText.t(ja: "対戦相手", en: "Rivals")) {
                Picker(AppText.t(ja: "対戦相手", en: "Rivals"), selection: opponentSelection) {
                    ForEach(OpponentSetting.allCases) { setting in
                        Text(setting.label).tag(setting)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isOpponentLocked)
            }

            if includeCPU {
                SettingsRow(title: AppText.t(ja: "CPU強さ", en: "CPU")) {
                    Picker(AppText.t(ja: "CPU強さ", en: "CPU"), selection: $cpuStrength) {
                        ForEach(CPUStrength.allCases) { strength in
                            Text(strength.label).tag(strength)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(isConfigurationLocked)
                }
            }

            SettingsRow(title: AppText.t(ja: "再生時間", en: "Play Time")) {
                Picker(AppText.t(ja: "秒", en: "Seconds"), selection: $clipDuration) {
                    ForEach([3.0, 5.0, 8.0, 10.0], id: \.self) { seconds in
                        Text(AppText.t(ja: "\(Int(seconds))秒", en: "\(Int(seconds))s")).tag(seconds)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isConfigurationLocked)
            }
        }
        .padding(14)
        .background(FliClipTheme.cardSurface.opacity(0.70), in: RoundedRectangle(cornerRadius: 20))
    }

    private var opponentSelection: Binding<OpponentSetting> {
        Binding {
            OpponentSetting(includeCPU: includeCPU, humanPlayerCount: humanPlayerCount)
        } set: { setting in
            switch setting {
            case .cpu:
                includeCPU = true
            case .opponent1:
                includeCPU = false
                humanPlayerCount = 2
            case .opponent2:
                includeCPU = false
                humanPlayerCount = 3
            case .opponent3:
                includeCPU = false
                humanPlayerCount = 4
            }
        }
    }
}

private struct SettingsRow<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(FliClipTheme.ink.opacity(0.74))
                .frame(width: 72, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            content
        }
        .frame(minHeight: 36)
    }
}

struct FliClipFilledButtonStyle: ButtonStyle {
    var color: Color

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? .white : FliClipTheme.ink.opacity(0.38))
            .background(
                isEnabled ? color.opacity(configuration.isPressed ? 0.72 : 1) : color.opacity(0.18),
                in: Capsule()
            )
            .overlay {
                if !isEnabled {
                    Capsule()
                        .stroke(FliClipTheme.ink.opacity(0.08), lineWidth: 1)
                }
            }
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1)
            .opacity(isEnabled ? 1 : 0.72)
    }
}
