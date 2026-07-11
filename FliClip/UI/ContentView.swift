import PhotosUI
import SwiftUI

private enum AppScreen {
    case home
    case game
}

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

struct AwardFlight: Identifiable, Equatable {
    let id = UUID()
    let playerIndex: Int
}

struct ContentView: View {
    @StateObject private var library = VideoLibrary()
    @StateObject private var engine = MemoryGameEngine()
    @StateObject private var purchaseManager = PurchaseManager()
    @StateObject private var gameCenter = GameCenterService()
    @StateObject private var questionHistory = QuestionHistoryStore()

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isShowingOnlinePass = false
    @State private var didRequestGameCenterAuthentication = false
    @State private var cardCount = 12
    @State private var humanPlayerCount = 2
    @State private var includeCPU = true
    @State private var cpuStrength: CPUStrength = .normal
    @State private var clipDuration = 5.0
    @State private var activePlayback: PlaybackRequest?
    @State private var playbackTimeoutTask: Task<Void, Never>?
    @State private var playbackTimeoutRequestID: PlaybackRequest.ID?
    @State private var dismissedPlaybackRequest: PlaybackRequest?
    @State private var activeOnlineMatchID: String?
    @State private var activeOnlineHostGamePlayerID: String?
    @State private var processedOnlineSessionStartIDs: Set<String> = []
    @State private var processedOnlineSetupToken: String?
    @State private var processedOnlineSelectionIDs: Set<String> = []
    @State private var processedOnlinePlaybackFinishIDs: Set<String> = []
    @State private var processedOnlineStateAckIDs: Set<String> = []
    @State private var processedOnlineResolutionIDs: Set<String> = []
    @State private var processedOnlineMatchEndIDs: Set<String> = []
    @State private var processedOnlineDisconnectionIDs: Set<String> = []
    @State private var processedOnlineSnapshotIDs: Set<String> = []
    @State private var processedOnlineResyncRequestIDs: Set<String> = []
    @State private var pendingOnlineSelections: [OnlineCardSelection] = []
    @State private var pendingOnlineTurnResolution: OnlineTurnResolution?
    @State private var pendingOnlineSnapshot: OnlineMatchSnapshot?
    @State private var pendingOnlinePlaybackSelectionID: String?
    @State private var pendingHostStateAckID: String?
    @State private var onlinePlaybackFinishedBySelection: [String: Set<String>] = [:]
    @State private var onlineStateAckedPlayersByStateID: [String: Set<String>] = [:]
    @State private var isOnlineSessionActive = false
    @State private var onlineSessionPlayerCount = 0
    @State private var isRunningCPUTurn = false
    @State private var screen: AppScreen = .home
    @State private var showSplash = true
    @State private var dealID = UUID()
    @State private var awardFlight: AwardFlight?
    @State private var currentGameHistoryShareText: String?
    @FocusState private var isYouTubeFieldFocused: Bool

    var body: some View {
        ZStack {
            switch screen {
            case .home:
                homeView(allowsInteraction: true)
            case .game:
                GamePlayView(
                    engine: engine,
                    dealID: dealID,
                    awardFlight: awardFlight,
                    onlineStatus: onlineBoardStatus,
                    resultShareText: activeOnlineMatchID == nil ? nil : currentGameHistoryShareText,
                    disabled: isGameInputDisabled,
                    onTapCard: playCard,
                    onClose: closeGame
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
        .fullScreenCover(item: $activePlayback, onDismiss: playbackDidDismiss) { request in
            FullScreenPlaybackView(
                request: request,
                onClose: closePlayback,
                onPlaybackStarted: playbackDidStart
            )
        }
        .onChange(of: activePlayback?.id) { _ in
            cancelPlaybackTimeout()
        }
        .sheet(isPresented: $isShowingOnlinePass) {
            OnlinePassSheet(purchaseManager: purchaseManager)
        }
        .onChange(of: selectedPhotoItems) { newItems in
            guard !newItems.isEmpty else {
                return
            }
            let requiredCount = requiredVideoSourceCount
            Task {
                await library.addPhotoItems(newItems, requiredCount: requiredCount)
            }
        }
        .onAppear {
            guard !didRequestGameCenterAuthentication else {
                return
            }
            didRequestGameCenterAuthentication = true
            gameCenter.authenticate()
        }
        .onChange(of: gameCenter.receivedSessionStarted) { sessionStarted in
            guard let sessionStarted else {
                return
            }
            handleOnlineSessionStarted(sessionStarted)
        }
        .onChange(of: gameCenter.receivedSetup) { setup in
            guard let setup else {
                return
            }
            startOnlineGame(setup: setup)
        }
        .onChange(of: gameCenter.receivedPlaybackFinished) { finished in
            guard let finished else {
                return
            }
            handleOnlinePlaybackFinished(finished)
        }
        .onChange(of: gameCenter.receivedStateAcknowledgement) { acknowledgement in
            guard let acknowledgement else {
                return
            }
            handleOnlineStateAcknowledgement(acknowledgement)
        }
        .onChange(of: gameCenter.receivedCardSelection) { selection in
            guard let selection else {
                return
            }
            playRemoteCardSelection(selection)
        }
        .onChange(of: gameCenter.receivedTurnResolution) { resolution in
            guard let resolution else {
                return
            }
            handleOnlineTurnResolution(resolution)
        }
        .onChange(of: gameCenter.receivedMatchEnd) { matchEnd in
            guard let matchEnd else {
                return
            }
            handleOnlineMatchEnd(matchEnd)
        }
        .onChange(of: gameCenter.receivedPlayerDisconnection) { disconnection in
            guard let disconnection else {
                return
            }
            handleOnlinePlayerDisconnection(disconnection)
        }
        .onChange(of: gameCenter.receivedMatchSnapshot) { snapshot in
            guard let snapshot else {
                return
            }
            handleOnlineSnapshot(snapshot)
        }
        .onChange(of: gameCenter.receivedResyncRequest) { request in
            guard let request else {
                return
            }
            handleOnlineResyncRequest(request)
        }
    }

    private func homeView(allowsInteraction: Bool) -> some View {
        HomeView(
            library: library,
            youtubeInput: $library.youtubeInput,
            selectedPhotoItems: $selectedPhotoItems,
            cardCount: $cardCount,
            humanPlayerCount: $humanPlayerCount,
            includeCPU: $includeCPU,
            cpuStrength: $cpuStrength,
            clipDuration: $clipDuration,
            purchaseManager: purchaseManager,
            gameCenter: gameCenter,
            questionHistory: questionHistory,
            isOnlineSessionActive: isOnlineSessionActive,
            onAddYouTube: addYouTubeSources,
            onStart: startGame,
            onInviteOnlineFriends: inviteOnlineFriends,
            onBeginOnlineSession: beginOnlineSession,
            onStartOnlineGame: startOnlineHostedGame,
            onEndOnlineSession: endOnlineSession,
            onShowOnlinePass: { isShowingOnlinePass = true },
            onPlayHistory: playHistoryEntry
        )
        .focused($isYouTubeFieldFocused)
        .allowsHitTesting(allowsInteraction)
    }

    private func playCard(_ card: GameCard) {
        guard activeOnlineMatchID == nil || isLocalOnlineTurn else {
            return
        }

        guard let source = engine.selectCard(id: card.id) else {
            return
        }
        if let activeOnlineMatchID {
            guard let selection = gameCenter.sendCardSelection(cardID: card.id, matchID: activeOnlineMatchID) else {
                requestOnlineResync(reason: AppText.t(ja: "カード選択を送信できませんでした", en: "Could not send card selection"))
                return
            }
            beginOnlinePlaybackGate(for: selection)
            activePlayback = PlaybackRequest(source: source, onlineSelection: selection)
        } else {
            activePlayback = PlaybackRequest(source: source)
        }
    }

    private func playbackDidDismiss() {
        cancelPlaybackTimeout()
        let dismissedRequest = dismissedPlaybackRequest
        dismissedPlaybackRequest = nil

        guard let dismissedRequest else {
            return
        }

        if activeOnlineMatchID != nil {
            if let selection = dismissedRequest.onlineSelection {
                completeOnlinePlayback(selection)
                guard isOnlinePlaybackComplete(selectionID: selection.id) else {
                    gameCenter.setStatus(AppText.t(ja: "他のプレイヤーの動画再生完了を待っています。", en: "Waiting for other players to finish the video."))
                    return
                }
                pendingOnlinePlaybackSelectionID = nil
            }
            onlinePlaybackDidDismiss()
            return
        }

        if let resolution = engine.resolveTurnIfReady(), resolution.matched {
            awardFlight = AwardFlight(playerIndex: resolution.playerIndex)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1020))
                awardFlight = nil
                continueAfterPlayback()
            }
        } else {
            continueAfterPlayback()
        }
    }

    private func playbackDidStart(_ requestID: PlaybackRequest.ID) {
        guard let request = activePlayback,
              request.id == requestID,
              !request.isHistoryPlayback else {
            return
        }

        scheduleActivePlaybackTimeout(for: requestID)
    }

    private func closePlayback(_ requestID: PlaybackRequest.ID) {
        guard let request = activePlayback,
              request.id == requestID else {
            return
        }
        dismissedPlaybackRequest = request
        activePlayback = nil
    }

    private func scheduleActivePlaybackTimeout(for requestID: PlaybackRequest.ID) {
        guard let request = activePlayback,
              request.id == requestID,
              !request.isHistoryPlayback else {
            return
        }
        guard playbackTimeoutRequestID != requestID else {
            return
        }

        cancelPlaybackTimeout()
        playbackTimeoutRequestID = requestID
        let timeout = clipDuration
        playbackTimeoutTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(timeout))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let request = activePlayback,
                  request.id == requestID else {
                return
            }
            dismissedPlaybackRequest = request
            activePlayback = nil
        }
    }

    private func cancelPlaybackTimeout() {
        playbackTimeoutTask?.cancel()
        playbackTimeoutTask = nil
        playbackTimeoutRequestID = nil
    }

    private func startGame() {
        guard library.sources.count == requiredVideoSourceCount else {
            return
        }

        if isOnlineSessionActive {
            startOnlineHostedGame()
            return
        }

        activeOnlineMatchID = nil
        activeOnlineHostGamePlayerID = nil
        processedOnlineSessionStartIDs.removeAll()
        processedOnlineSetupToken = nil
        processedOnlineSelectionIDs.removeAll()
        processedOnlinePlaybackFinishIDs.removeAll()
        processedOnlineStateAckIDs.removeAll()
        processedOnlineResolutionIDs.removeAll()
        processedOnlineMatchEndIDs.removeAll()
        processedOnlineDisconnectionIDs.removeAll()
        processedOnlineSnapshotIDs.removeAll()
        processedOnlineResyncRequestIDs.removeAll()
        pendingOnlineSelections.removeAll()
        pendingOnlineTurnResolution = nil
        pendingOnlineSnapshot = nil
        pendingOnlinePlaybackSelectionID = nil
        pendingHostStateAckID = nil
        onlinePlaybackFinishedBySelection.removeAll()
        onlineStateAckedPlayersByStateID.removeAll()
        currentGameHistoryShareText = nil

        engine.start(
            sources: library.sources,
            requestedCardCount: cardCount,
            humanPlayerCount: humanPlayerCount,
            includeCPU: includeCPU,
            cpuStrength: cpuStrength
        )

        guard !engine.cards.isEmpty else {
            return
        }

        recordCurrentGameHistory()
        dealID = UUID()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            screen = .game
        }
        runCPUIfNeeded()
    }

    private func runCPUIfNeeded() {
        guard screen == .game,
              engine.currentPlayer.isCPU,
              !engine.isGameComplete,
              activePlayback == nil,
              !isRunningCPUTurn else {
            return
        }

        isRunningCPUTurn = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            if let card = engine.chooseCPUCard(),
               let source = engine.selectCard(id: card.id) {
                activePlayback = PlaybackRequest(source: source)
            }
            isRunningCPUTurn = false
        }
    }

    private func addYouTubeSources() {
        Task {
            await library.addYouTubeEntries(targetPairCount: requiredVideoSourceCount)
            isYouTubeFieldFocused = false
        }
    }

    private func inviteOnlineFriends() {
        guard purchaseManager.isEveryoneBattlePassUnlocked else {
            isShowingOnlinePass = true
            return
        }

        gameCenter.inviteFriends()
    }

    private func findNearbyOnlinePlayers() {
        guard purchaseManager.isEveryoneBattlePassUnlocked else {
            isShowingOnlinePass = true
            return
        }

        gameCenter.findNearbyPlayers()
    }

    private func beginOnlineSession() {
        guard purchaseManager.isEveryoneBattlePassUnlocked else {
            isShowingOnlinePass = true
            return
        }

        guard canStartOnlineHostedGame else {
            setOnlineGameSourceStatus()
            return
        }

        guard let players = gameCenter.beginSession() else {
            return
        }

        isOnlineSessionActive = true
        onlineSessionPlayerCount = players.count
        includeCPU = false
        humanPlayerCount = max(2, min(4, players.count))
        startOnlineHostedGame()
    }

    private func startOnlineHostedGame() {
        guard gameCenter.isHost else {
            gameCenter.setStatus(AppText.t(ja: "ホストがゲームを開始するまで待ってください。", en: "Wait for the host to start the game."))
            return
        }

        guard canStartOnlineHostedGame else {
            setOnlineGameSourceStatus()
            return
        }

        gameCenter.sendGameSetup(
            sources: library.sources,
            cardCount: cardCount,
            clipDuration: clipDuration
        )
    }

    private func setOnlineGameSourceStatus() {
        gameCenter.setStatus(AppText.t(
            ja: "みんなで対戦ではYouTubeソースを\(requiredVideoSourceCount)本設定してください。",
            en: "Online sessions require \(requiredVideoSourceCount) YouTube sources."
        ))
    }

    private func handleOnlineSessionStarted(_ sessionStarted: OnlineSessionStarted) {
        guard processedOnlineSessionStartIDs.insert(sessionStarted.id).inserted,
              sessionStarted.hostGamePlayerID != gameCenter.localGamePlayerID else {
            return
        }

        activeOnlineHostGamePlayerID = sessionStarted.hostGamePlayerID
        isOnlineSessionActive = true
        onlineSessionPlayerCount = sessionStarted.playerCount
        includeCPU = false
        humanPlayerCount = max(2, min(4, sessionStarted.playerCount))
        gameCenter.setStatus(AppText.t(ja: "ホストが対戦を開始しました。ゲーム設定を待っています。", en: "The host started the session. Waiting for game settings."))
    }

    private func startOnlineGame(setup: OnlineMatchSetupPayload) {
        let setupToken = "\(setup.matchID)-\(setup.createdAt.timeIntervalSince1970)"
        guard processedOnlineSetupToken != setupToken else {
            return
        }

        processedOnlineSetupToken = setupToken
        processedOnlineSelectionIDs.removeAll()
        processedOnlinePlaybackFinishIDs.removeAll()
        processedOnlineStateAckIDs.removeAll()
        processedOnlineResolutionIDs.removeAll()
        processedOnlineMatchEndIDs.removeAll()
        processedOnlineDisconnectionIDs.removeAll()
        processedOnlineSnapshotIDs.removeAll()
        processedOnlineResyncRequestIDs.removeAll()
        pendingOnlineSelections.removeAll()
        pendingOnlineTurnResolution = nil
        pendingOnlineSnapshot = nil
        pendingOnlinePlaybackSelectionID = nil
        pendingHostStateAckID = nil
        onlinePlaybackFinishedBySelection.removeAll()
        onlineStateAckedPlayersByStateID.removeAll()
        currentGameHistoryShareText = nil
        activeOnlineMatchID = setup.matchID
        activeOnlineHostGamePlayerID = setup.hostGamePlayerID
        isOnlineSessionActive = true
        onlineSessionPlayerCount = setup.players.count
        includeCPU = false
        humanPlayerCount = max(2, min(4, setup.players.count))
        clipDuration = setup.clipDuration
        engine.startOnline(setup: setup)

        guard !engine.cards.isEmpty else {
            gameCenter.setStatus(AppText.t(ja: "オンライン対戦のカードを読み込めませんでした。", en: "Could not load online match cards."))
            return
        }

        recordCurrentGameHistory()
        dealID = UUID()
        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) {
            screen = .game
        }
        gameCenter.setStatus(AppText.t(ja: "オンライン対戦を開始しました。", en: "Online match started."))
    }

    private func playRemoteCardSelection(_ selection: OnlineCardSelection) {
        guard activeOnlineMatchID == selection.matchID,
              processedOnlineSelectionIDs.insert(selection.id).inserted,
              selection.playerGamePlayerID != gameCenter.localGamePlayerID else {
            return
        }

        pendingOnlineSelections.append(selection)
        processNextPendingOnlineSelection()
    }

    private func processNextPendingOnlineSelection() {
        guard activeOnlineMatchID != nil,
              activePlayback == nil,
              awardFlight == nil,
              pendingOnlinePlaybackSelectionID == nil,
              pendingHostStateAckID == nil,
              pendingOnlineTurnResolution == nil,
              engine.selectedCount < 2,
              !pendingOnlineSelections.isEmpty else {
            return
        }

        let selection = pendingOnlineSelections.removeFirst()
        guard engine.currentPlayer.gamePlayerID == selection.playerGamePlayerID,
              let card = engine.cards.first(where: { $0.id == selection.cardID }),
              let source = engine.selectCard(id: card.id) else {
            gameCenter.setStatus(AppText.t(ja: "オンライン対戦のカード選択を反映できませんでした。", en: "Could not apply the online card selection."))
            requestOnlineResync(reason: AppText.t(ja: "カード選択を反映できませんでした", en: "Could not apply card selection"))
            return
        }

        beginOnlinePlaybackGate(for: selection)
        activePlayback = PlaybackRequest(source: source, onlineSelection: selection)
    }

    private func beginOnlinePlaybackGate(for selection: OnlineCardSelection) {
        pendingOnlinePlaybackSelectionID = selection.id
        if onlinePlaybackFinishedBySelection[selection.id] == nil {
            onlinePlaybackFinishedBySelection[selection.id] = []
        }
    }

    private func completeOnlinePlayback(_ selection: OnlineCardSelection) {
        gameCenter.sendPlaybackFinished(selection: selection)
        if let localGamePlayerID = gameCenter.localGamePlayerID {
            recordOnlinePlaybackFinished(selectionID: selection.id, playerGamePlayerID: localGamePlayerID)
        }
    }

    private func handleOnlinePlaybackFinished(_ finished: OnlinePlaybackFinished) {
        guard activeOnlineMatchID == finished.matchID,
              processedOnlinePlaybackFinishIDs.insert(finished.id).inserted,
              engine.containsCards(ids: [finished.cardID]) else {
            return
        }

        recordOnlinePlaybackFinished(selectionID: finished.selectionID, playerGamePlayerID: finished.playerGamePlayerID)

        guard pendingOnlinePlaybackSelectionID == finished.selectionID,
              activePlayback == nil,
              isOnlinePlaybackComplete(selectionID: finished.selectionID) else {
            return
        }

        pendingOnlinePlaybackSelectionID = nil
        onlinePlaybackDidDismiss()
    }

    private func recordOnlinePlaybackFinished(selectionID: String, playerGamePlayerID: String) {
        onlinePlaybackFinishedBySelection[selectionID, default: []].insert(playerGamePlayerID)
    }

    private func isOnlinePlaybackComplete(selectionID: String) -> Bool {
        let requiredPlayerIDs = Set(engine.players.compactMap { player in
            player.isConnected ? player.gamePlayerID : nil
        })
        guard !requiredPlayerIDs.isEmpty else {
            return false
        }
        return onlinePlaybackFinishedBySelection[selectionID, default: []].isSuperset(of: requiredPlayerIDs)
    }

    private func beginHostStateAckGate(for stateID: String) {
        guard isOnlineHost else {
            return
        }

        pendingHostStateAckID = stateID
        onlineStateAckedPlayersByStateID[stateID] = []
        if let localGamePlayerID = gameCenter.localGamePlayerID {
            recordOnlineStateAcknowledgement(stateID: stateID, playerGamePlayerID: localGamePlayerID)
        }
    }

    private func handleOnlineStateAcknowledgement(_ acknowledgement: OnlineStateAcknowledgement) {
        guard activeOnlineMatchID == acknowledgement.matchID,
              processedOnlineStateAckIDs.insert(acknowledgement.id).inserted else {
            return
        }

        recordOnlineStateAcknowledgement(
            stateID: acknowledgement.stateID,
            playerGamePlayerID: acknowledgement.playerGamePlayerID
        )

        guard pendingHostStateAckID == acknowledgement.stateID,
              isOnlineStateAcknowledged(stateID: acknowledgement.stateID) else {
            return
        }

        pendingHostStateAckID = nil
        continueAfterPlayback()
    }

    private func recordOnlineStateAcknowledgement(stateID: String, playerGamePlayerID: String) {
        onlineStateAckedPlayersByStateID[stateID, default: []].insert(playerGamePlayerID)
    }

    private func isOnlineStateAcknowledged(stateID: String) -> Bool {
        let requiredPlayerIDs = Set(engine.players.compactMap { player in
            player.isConnected ? player.gamePlayerID : nil
        })
        guard !requiredPlayerIDs.isEmpty else {
            return false
        }
        return onlineStateAckedPlayersByStateID[stateID, default: []].isSuperset(of: requiredPlayerIDs)
    }

    private func onlinePlaybackDidDismiss() {
        if let pendingOnlineTurnResolution {
            applyOnlineTurnResolution(pendingOnlineTurnResolution)
            return
        }

        guard engine.selectedCount == 2 else {
            continueAfterPlayback()
            return
        }

        guard isOnlineHost else {
            gameCenter.setStatus(AppText.t(ja: "ホストのターン結果を待っています。", en: "Waiting for the host's turn result."))
            return
        }

        guard let localGamePlayerID = gameCenter.localGamePlayerID,
              let activeOnlineMatchID,
              let resolution = engine.resolveTurnIfReady() else {
            continueAfterPlayback()
            return
        }

        let onlineResolution = OnlineTurnResolution(
            id: UUID().uuidString,
            matchID: activeOnlineMatchID,
            resolvingPlayerGamePlayerID: engine.players[resolution.playerIndex].gamePlayerID ?? localGamePlayerID,
            selectedCardIDs: resolution.selectedCardIDs,
            matched: resolution.matched,
            scores: engine.players.compactMap { player in
                guard let gamePlayerID = player.gamePlayerID else {
                    return nil
                }
                return OnlinePlayerScore(gamePlayerID: gamePlayerID, score: player.score)
            },
            nextPlayerGamePlayerID: engine.isGameComplete ? nil : engine.currentPlayer.gamePlayerID,
            isGameComplete: engine.isGameComplete,
            resolvedAt: Date()
        )
        if !onlineResolution.isGameComplete {
            beginHostStateAckGate(for: onlineResolution.id)
        }
        gameCenter.sendTurnResolution(onlineResolution)
        sendOnlineSnapshotIfHost()
        finishResolvedTurn(resolution)
    }

    private func handleOnlineTurnResolution(_ resolution: OnlineTurnResolution) {
        guard activeOnlineMatchID == resolution.matchID,
              processedOnlineResolutionIDs.insert(resolution.id).inserted else {
            return
        }

        guard engine.containsCards(ids: resolution.selectedCardIDs) else {
            gameCenter.setStatus(AppText.t(ja: "オンライン対戦のターン結果を反映できませんでした。", en: "Could not apply the online turn result."))
            requestOnlineResync(reason: AppText.t(ja: "ターン結果のカードが見つかりません", en: "Turn result cards were missing"))
            return
        }

        if activePlayback != nil || pendingOnlinePlaybackSelectionID != nil {
            pendingOnlineTurnResolution = resolution
            return
        }

        applyOnlineTurnResolution(resolution)
    }

    private func applyOnlineTurnResolution(_ resolution: OnlineTurnResolution) {
        pendingOnlineTurnResolution = nil
        guard let resolvedTurn = engine.applyOnlineTurnResolution(resolution) else {
            return
        }
        if !isOnlineHost {
            gameCenter.sendStateAcknowledgement(matchID: resolution.matchID, stateID: resolution.id)
        }
        finishResolvedTurn(resolvedTurn)
    }

    private func handleOnlineMatchEnd(_ matchEnd: OnlineMatchEnd) {
        guard (activeOnlineMatchID == matchEnd.matchID || gameCenter.activeMatchID == matchEnd.matchID),
              processedOnlineMatchEndIDs.insert(matchEnd.id).inserted,
              matchEnd.hostGamePlayerID != gameCenter.localGamePlayerID else {
            return
        }

        endOnlineMatchLocally(message: message(for: matchEnd.reason))
    }

    private func handleOnlinePlayerDisconnection(_ disconnection: OnlinePlayerDisconnection) {
        guard activeOnlineMatchID == disconnection.matchID,
              processedOnlineDisconnectionIDs.insert(disconnection.id).inserted else {
            return
        }

        guard isOnlineHost || disconnection.nextPlayerGamePlayerID != nil else {
            return
        }

        let nextPlayerGamePlayerID = disconnection.nextPlayerGamePlayerID
            ?? engine.nextConnectedGamePlayerID(after: disconnection.disconnectedGamePlayerID)

        let authoritativeDisconnection = OnlinePlayerDisconnection(
            id: disconnection.id,
            matchID: disconnection.matchID,
            disconnectedGamePlayerID: disconnection.disconnectedGamePlayerID,
            nextPlayerGamePlayerID: nextPlayerGamePlayerID,
            sentAt: disconnection.sentAt
        )

        engine.markPlayerDisconnected(
            gamePlayerID: disconnection.disconnectedGamePlayerID,
            nextPlayerGamePlayerID: nextPlayerGamePlayerID
        )
        pendingOnlineSelections.removeAll { selection in
            selection.playerGamePlayerID == disconnection.disconnectedGamePlayerID
        }

        if isOnlineHost, disconnection.nextPlayerGamePlayerID == nil {
            gameCenter.sendPlayerDisconnection(authoritativeDisconnection)
            sendOnlineSnapshotIfHost()
        }

        if endOnlineMatchIfNotEnoughPlayers() {
            return
        }

        if let pendingHostStateAckID,
           isOnlineStateAcknowledged(stateID: pendingHostStateAckID) {
            self.pendingHostStateAckID = nil
        }

        continueAfterPlayback()
    }

    private func handleOnlineSnapshot(_ snapshot: OnlineMatchSnapshot) {
        guard activeOnlineMatchID == snapshot.matchID,
              snapshot.hostGamePlayerID == activeOnlineHostGamePlayerID,
              snapshot.hostGamePlayerID != gameCenter.localGamePlayerID,
              processedOnlineSnapshotIDs.insert(snapshot.id).inserted else {
            return
        }

        if activePlayback != nil || awardFlight != nil || pendingOnlinePlaybackSelectionID != nil {
            pendingOnlineSnapshot = snapshot
            return
        }

        applyOnlineSnapshot(snapshot)
    }

    private func applyOnlineSnapshot(_ snapshot: OnlineMatchSnapshot) {
        pendingOnlineSnapshot = nil
        guard snapshotPreservesCurrentSelection(snapshot) else {
            continueAfterPlayback()
            return
        }

        pendingOnlineSelections.removeAll()
        pendingOnlineTurnResolution = nil
        pendingOnlinePlaybackSelectionID = nil
        onlinePlaybackFinishedBySelection.removeAll()
        engine.applyOnlineSnapshot(snapshot)
        continueAfterPlayback()
    }

    private func snapshotPreservesCurrentSelection(_ snapshot: OnlineMatchSnapshot) -> Bool {
        let selectedIDs = engine.selectedIDs
        guard !selectedIDs.isEmpty else {
            return true
        }

        let statesByCardID = Dictionary(uniqueKeysWithValues: snapshot.cards.map { ($0.cardID, $0.state) })
        return selectedIDs.allSatisfy { cardID in
            statesByCardID[cardID] == .selected
        }
    }

    private func handleOnlineResyncRequest(_ request: OnlineResyncRequest) {
        guard activeOnlineMatchID == request.matchID,
              processedOnlineResyncRequestIDs.insert(request.id).inserted,
              isOnlineHost,
              request.requesterGamePlayerID != gameCenter.localGamePlayerID else {
            return
        }

        gameCenter.setStatus(AppText.t(ja: "参加者へオンライン対戦の状態を再同期しました。", en: "Resynced the online match state."))
        sendOnlineSnapshotIfHost()
    }

    private func finishResolvedTurn(_ resolution: TurnResolution) {
        if resolution.matched {
            awardFlight = AwardFlight(playerIndex: resolution.playerIndex)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1020))
                awardFlight = nil
                continueAfterPlayback()
            }
        } else {
            continueAfterPlayback()
        }
    }

    private func continueAfterPlayback() {
        if activeOnlineMatchID != nil {
            guard pendingHostStateAckID == nil else {
                return
            }
            if let pendingOnlineSnapshot {
                applyOnlineSnapshot(pendingOnlineSnapshot)
                return
            }
            processNextPendingOnlineSelection()
        } else {
            runCPUIfNeeded()
        }
    }

    private func closeGame() {
        let wasOnline = activeOnlineMatchID != nil
        clearOnlineState()
        currentGameHistoryShareText = nil
        screen = .home

        guard wasOnline else {
            return
        }

        gameCenter.setStatus(AppText.t(ja: "ゲームが終了しました。設定を変更して次のゲームを開始できます。", en: "The game ended. Change settings to start the next game."))
    }

    private func endOnlineMatchLocally(message: String) {
        activePlayback = nil
        awardFlight = nil
        if gameCenter.activeMatchID != nil {
            gameCenter.disconnectActiveMatch()
        }
        clearOnlineState()
        isOnlineSessionActive = false
        onlineSessionPlayerCount = 0
        currentGameHistoryShareText = nil
        gameCenter.setStatus(message)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) {
            screen = .home
        }
    }

    private func clearOnlineState() {
        activeOnlineMatchID = nil
        activeOnlineHostGamePlayerID = nil
        processedOnlineSessionStartIDs.removeAll()
        pendingOnlineSelections.removeAll()
        processedOnlineSelectionIDs.removeAll()
        processedOnlinePlaybackFinishIDs.removeAll()
        processedOnlineStateAckIDs.removeAll()
        processedOnlineResolutionIDs.removeAll()
        processedOnlineMatchEndIDs.removeAll()
        processedOnlineDisconnectionIDs.removeAll()
        processedOnlineSnapshotIDs.removeAll()
        processedOnlineResyncRequestIDs.removeAll()
        pendingOnlineTurnResolution = nil
        pendingOnlineSnapshot = nil
        pendingOnlinePlaybackSelectionID = nil
        pendingHostStateAckID = nil
        onlinePlaybackFinishedBySelection.removeAll()
        onlineStateAckedPlayersByStateID.removeAll()
    }

    private func endOnlineSession() {
        if gameCenter.isHost,
           let matchID = gameCenter.activeMatchID,
           let hostGamePlayerID = gameCenter.localGamePlayerID {
            gameCenter.sendMatchEnd(matchID: matchID, hostGamePlayerID: hostGamePlayerID, reason: .hostLeft)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                gameCenter.disconnectActiveMatch()
            }
        } else {
            gameCenter.disconnectActiveMatch()
        }

        clearOnlineState()
        isOnlineSessionActive = false
        onlineSessionPlayerCount = 0
        currentGameHistoryShareText = nil
        screen = .home
    }

    private func playHistoryEntry(_ entry: QuestionHistoryEntry) {
        activePlayback = PlaybackRequest(source: entry.videoSource, isHistoryPlayback: true)
    }

    private func recordCurrentGameHistory() {
        let sources = engine.cards.map(\.source)
        let session = questionHistory.recordGame(sources: sources)
        currentGameHistoryShareText = questionHistory.shareText(for: session)
    }

    private var requiredVideoSourceCount: Int {
        cardCount / 2
    }

    private var isGameInputDisabled: Bool {
        if activeOnlineMatchID != nil {
            return activePlayback != nil
                || awardFlight != nil
                || pendingOnlinePlaybackSelectionID != nil
                || pendingHostStateAckID != nil
                || !isLocalOnlineTurn
        }
        return engine.currentPlayer.isCPU || activePlayback != nil || awardFlight != nil
    }

    private var isLocalOnlineTurn: Bool {
        guard let localGamePlayerID = gameCenter.localGamePlayerID else {
            return false
        }
        return engine.currentPlayer.gamePlayerID == localGamePlayerID
    }

    private var isOnlineHost: Bool {
        guard let activeOnlineHostGamePlayerID,
              let localGamePlayerID = gameCenter.localGamePlayerID else {
            return false
        }
        return activeOnlineHostGamePlayerID == localGamePlayerID
    }

    private func sendOnlineSnapshotIfHost() {
        guard isOnlineHost,
              let activeOnlineMatchID,
              let activeOnlineHostGamePlayerID else {
            return
        }

        let snapshot = engine.makeOnlineSnapshot(
            matchID: activeOnlineMatchID,
            hostGamePlayerID: activeOnlineHostGamePlayerID
        )
        gameCenter.sendMatchSnapshot(snapshot)
    }

    private func requestOnlineResync(reason: String) {
        guard !isOnlineHost,
              let activeOnlineMatchID else {
            return
        }

        gameCenter.requestMatchResync(matchID: activeOnlineMatchID, reason: reason)
    }

    private func endOnlineMatchIfNotEnoughPlayers() -> Bool {
        guard isOnlineHost,
              activeOnlineMatchID != nil,
              engine.connectedOnlinePlayerCount < 2,
              let activeOnlineMatchID,
              let activeOnlineHostGamePlayerID else {
            return false
        }

        gameCenter.sendMatchEnd(
            matchID: activeOnlineMatchID,
            hostGamePlayerID: activeOnlineHostGamePlayerID,
            reason: .notEnoughPlayers
        )

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            endOnlineMatchLocally(message: AppText.t(ja: "参加者が1人になったため、オンライン対戦を終了しました。", en: "Only one player remained, so the online match ended."))
        }
        return true
    }

    private var onlineBoardStatus: String? {
        guard activeOnlineMatchID != nil else {
            return nil
        }

        if engine.isGameComplete {
            return AppText.t(ja: "オンライン対戦終了", en: "Online match finished")
        }
        if activePlayback != nil {
            return AppText.t(ja: "動画再生中", en: "Playing video")
        }
        if pendingOnlinePlaybackSelectionID != nil {
            return AppText.t(ja: "動画再生の同期待ち", en: "Waiting for video sync")
        }
        if pendingHostStateAckID != nil {
            return AppText.t(ja: "参加者の同期完了待ち", en: "Waiting for players to sync")
        }
        if pendingOnlineTurnResolution != nil {
            return AppText.t(ja: "ホストの結果を同期中", en: "Syncing host result")
        }
        if pendingOnlineSnapshot != nil {
            return AppText.t(ja: "最新状態を同期中", en: "Syncing latest state")
        }
        if isLocalOnlineTurn {
            return AppText.t(ja: "あなたの番", en: "Your turn")
        }
        return AppText.t(ja: "\(engine.currentPlayer.name) の操作待ち", en: "Waiting for \(engine.currentPlayer.name)")
    }

    private func message(for reason: OnlineMatchEnd.Reason) -> String {
        switch reason {
        case .hostLeft, .hostDisconnected:
            return AppText.t(ja: "ホストが退出したため、オンライン対戦を終了しました。", en: "The host left, so the online match ended.")
        case .notEnoughPlayers:
            return AppText.t(ja: "参加者が1人になったため、オンライン対戦を終了しました。", en: "Only one player remained, so the online match ended.")
        }
    }

    private var onlineEligibleSourceCount: Int {
        library.sources.filter { source in
            if case .youtube = source {
                return true
            }
            return false
        }.count
    }

    private var canStartOnlineHostedGame: Bool {
        library.sources.count == requiredVideoSourceCount && onlineEligibleSourceCount == requiredVideoSourceCount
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
        if gameCenter.activeMatch != nil || isOnlineSessionActive {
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
