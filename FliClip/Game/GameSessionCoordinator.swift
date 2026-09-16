import Combine
import Foundation
import SwiftUI

enum AppScreen {
    case home
    case game
}

struct AwardFlight: Identifiable, Equatable {
    let id = UUID()
    let playerIndex: Int
}

@MainActor
final class GameSessionCoordinator: ObservableObject {
    let library: VideoLibrary
    let engine: MemoryGameEngine
    let purchaseManager: PurchaseManager
    let questionHistory: QuestionHistoryStore
    private let gameCenter: any OnlineGameTransport
    private var eventSubscription: AnyCancellable?
    private var engineSubscription: AnyCancellable?
    private var cpuTask: Task<Void, Never>?
    private var awardTask: Task<Void, Never>?
    private var synchronizationTask: Task<Void, Never>?
    private var synchronizationStage: String?
    private var gameGeneration = UUID()
    private let cpuDelay: Duration
    private let awardDelay: Duration
    private let synchronizationTimeout: Duration
    private let videoStore: ManagedVideoStore
    private let managedVideoOwner = "game:\(UUID().uuidString)"

    init(
        library: VideoLibrary,
        engine: MemoryGameEngine,
        purchaseManager: PurchaseManager,
        gameCenter: any OnlineGameTransport,
        questionHistory: QuestionHistoryStore,
        cpuDelay: Duration = .milliseconds(650),
        awardDelay: Duration = .milliseconds(1020),
        synchronizationTimeout: Duration = .seconds(60),
        videoStore: ManagedVideoStore? = nil
    ) {
        self.library = library
        self.engine = engine
        self.purchaseManager = purchaseManager
        self.gameCenter = gameCenter
        self.questionHistory = questionHistory
        self.cpuDelay = cpuDelay
        self.awardDelay = awardDelay
        self.synchronizationTimeout = synchronizationTimeout
        self.videoStore = videoStore ?? .shared
        eventSubscription = gameCenter.events.sink { [weak self] event in
            self?.receive(event)
        }
        engineSubscription = engine.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
    }

    deinit {
        cpuTask?.cancel()
        awardTask?.cancel()
        playbackTimeoutTask?.cancel()
        synchronizationTask?.cancel()
        let store = videoStore
        let owner = managedVideoOwner
        Task { @MainActor in
            store.clearReferences(owner: owner)
        }
    }

    private func receive(_ event: OnlineMatchMessage) {
        objectWillChange.send()
        switch event {
        case let .sessionStarted(value): handleOnlineSessionStarted(value)
        case let .setup(value): startOnlineGame(setup: value)
        case let .cardSelected(value): playRemoteCardSelection(value)
        case let .playbackFinished(value): handleOnlinePlaybackFinished(value)
        case let .stateAcknowledged(value): handleOnlineStateAcknowledgement(value)
        case let .turnResolved(value): handleOnlineTurnResolution(value)
        case let .matchEnded(value): handleOnlineMatchEnd(value)
        case let .playerDisconnected(value): handleOnlinePlayerDisconnection(value)
        case let .stateSnapshot(value): handleOnlineSnapshot(value)
        case let .resyncRequested(value): handleOnlineResyncRequest(value)
        }
    }

    @Published var isShowingOnlinePass = false
    @Published var cardCount = 12
    @Published var humanPlayerCount = 2
    @Published var includeCPU = true
    @Published var cpuStrength: CPUStrength = .normal
    @Published var clipDuration = 5.0
    @Published var activePlayback: PlaybackRequest? {
        didSet {
            if oldValue?.id != activePlayback?.id {
                cancelPlaybackTimeout()
            }
        }
    }
    @Published var errorMessage: String?
    private var playbackTimeoutTask: Task<Void, Never>?
    private var playbackTimeoutRequestID: PlaybackRequest.ID?
    private var dismissedPlaybackRequest: PlaybackRequest?
    @Published var activeOnlineMatchID: String?
    private var activeOnlineHostGamePlayerID: String?
    private var processedOnlineSessionStartIDs: Set<String> = []
    private var processedOnlineSetupToken: String?
    private var processedOnlineSelectionIDs: Set<String> = []
    private var processedOnlinePlaybackFinishIDs: Set<String> = []
    private var processedOnlineStateAckIDs: Set<String> = []
    private var processedOnlineResolutionIDs: Set<String> = []
    private var processedOnlineMatchEndIDs: Set<String> = []
    private var processedOnlineDisconnectionIDs: Set<String> = []
    private var processedOnlineSnapshotIDs: Set<String> = []
    private var processedOnlineResyncRequestIDs: Set<String> = []
    private var pendingOnlineSelections: [OnlineCardSelection] = []
    private var pendingOnlineTurnResolution: OnlineTurnResolution?
    private var pendingOnlineSnapshot: OnlineMatchSnapshot?
    private var pendingOnlinePlaybackSelectionID: String?
    private var pendingHostStateAckID: String?
    private var isAwaitingHostResolution = false
    private var onlinePlaybackFinishedBySelection: [String: Set<String>] = [:]
    private var onlineStateAckedPlayersByStateID: [String: Set<String>] = [:]
    @Published var isOnlineSessionActive = false
    private var onlineSessionPlayerCount = 0
    @Published var isRunningCPUTurn = false
    @Published var screen: AppScreen = .home
    @Published var dealID = UUID()
    @Published var awardFlight: AwardFlight?
    @Published var currentGameHistoryShareText: String?

    func playCard(_ card: GameCard) {
        guard screen == .game, !isGameInputDisabled, !engine.isGameComplete else {
            return
        }

        guard let source = engine.selectCard(id: card.id) else {
            return
        }
        if let activeOnlineMatchID {
            guard let selection = gameCenter.sendCardSelection(cardID: card.id, matchID: activeOnlineMatchID) else {
                failGame(
                    message: AppText.t(ja: "カード選択を送信できないため、対戦を終了しました。", en: "The match ended because the card selection could not be sent."),
                    reason: .synchronizationFailed
                )
                return
            }
            beginOnlinePlaybackGate(for: selection)
            activePlayback = PlaybackRequest(source: source, onlineSelection: selection)
        } else {
            activePlayback = PlaybackRequest(source: source)
        }
    }

    func playbackDidDismiss() {
        cancelPlaybackTimeout()
        let dismissedRequest = dismissedPlaybackRequest
        dismissedPlaybackRequest = nil

        guard let dismissedRequest, !dismissedRequest.isHistoryPlayback, screen == .game else {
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
                updateSynchronizationDeadline()
            }
            onlinePlaybackDidDismiss()
            return
        }

        if let resolution = engine.resolveTurnIfReady() {
            finishResolvedTurn(resolution)
        } else {
            continueAfterPlayback()
        }
    }

    func playbackDidStart(_ requestID: PlaybackRequest.ID) {
        guard let request = activePlayback,
              request.id == requestID,
              !request.isHistoryPlayback else {
            return
        }

        scheduleActivePlaybackTimeout(for: requestID)
    }

    func closePlayback(_ requestID: PlaybackRequest.ID) {
        guard let request = activePlayback,
              request.id == requestID else {
            return
        }
        dismissedPlaybackRequest = request
        activePlayback = nil
    }

    func playbackDidFail(_ requestID: PlaybackRequest.ID, message: String) {
        guard let request = activePlayback, request.id == requestID else {
            return
        }
        if request.isHistoryPlayback {
            dismissedPlaybackRequest = nil
            activePlayback = nil
            videoStore.clearReferences(owner: managedVideoOwner)
            errorMessage = message
        } else {
            failGame(message: message, reason: .playbackFailed)
        }
    }

    private func failGame(message: String, reason: OnlineMatchEnd.Reason) {
        if activeOnlineMatchID != nil {
            endOnlineSession(reason: reason)
        } else {
            closeGame()
        }
        errorMessage = message
        gameCenter.setStatus(message)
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
        playbackTimeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(timeout))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  let request = self.activePlayback,
                  request.id == requestID else {
                return
            }
            self.closePlayback(requestID)
        }
    }

    private func cancelPlaybackTimeout() {
        playbackTimeoutTask?.cancel()
        playbackTimeoutTask = nil
        playbackTimeoutRequestID = nil
    }

    private func cancelGameTasks() {
        gameGeneration = UUID()
        cpuTask?.cancel()
        cpuTask = nil
        awardTask?.cancel()
        awardTask = nil
        synchronizationTask?.cancel()
        synchronizationTask = nil
        synchronizationStage = nil
        cancelPlaybackTimeout()
        isRunningCPUTurn = false
        awardFlight = nil
        dismissedPlaybackRequest = nil
        activePlayback = nil
    }

    private func reevaluateSynchronization() {
        if let stateID = pendingHostStateAckID, isOnlineStateAcknowledged(stateID: stateID) {
            pendingHostStateAckID = nil
        }
        if let selectionID = pendingOnlinePlaybackSelectionID,
           activePlayback == nil,
           isOnlinePlaybackComplete(selectionID: selectionID) {
            pendingOnlinePlaybackSelectionID = nil
            onlinePlaybackDidDismiss()
        } else {
            continueAfterPlayback()
        }
        updateSynchronizationDeadline()
    }

    private func updateSynchronizationDeadline() {
        let stage: String?
        if activeOnlineMatchID == nil {
            stage = nil
        } else if let selectionID = pendingOnlinePlaybackSelectionID {
            stage = "playback:\(selectionID)"
        } else if let stateID = pendingHostStateAckID {
            stage = "ack:\(stateID)"
        } else if isAwaitingHostResolution {
            stage = "resolution"
        } else {
            stage = nil
        }
        guard stage != synchronizationStage else {
            return
        }
        synchronizationTask?.cancel()
        synchronizationTask = nil
        synchronizationStage = stage
        guard let stage else {
            return
        }
        let generation = gameGeneration
        let timeout = synchronizationTimeout
        synchronizationTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard !Task.isCancelled, let self,
                  self.gameGeneration == generation,
                  self.synchronizationStage == stage else {
                return
            }
            self.failGame(
                message: AppText.t(
                    ja: "参加者との同期が時間内に完了しなかったため、対戦を終了しました。再接続してやり直してください。",
                    en: "The match ended because player synchronization timed out. Reconnect and try again."
                ),
                reason: .synchronizationFailed
            )
        }
    }

    func startGame() {
        guard library.sources.count == requiredVideoSourceCount else {
            return
        }

        if isOnlineSessionActive {
            startOnlineHostedGame()
            return
        }

        cancelGameTasks()
        clearOnlineState()
        processedOnlineSetupToken = nil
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

    func runCPUIfNeeded() {
        guard screen == .game,
              engine.currentPlayer.isCPU,
              !engine.isGameComplete,
              activePlayback == nil,
              !isRunningCPUTurn else {
            return
        }

        isRunningCPUTurn = true
        let generation = gameGeneration
        let delay = cpuDelay
        cpuTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.gameGeneration == generation else {
                return
            }
            self.isRunningCPUTurn = false
            self.cpuTask = nil
            guard self.screen == .game,
                  self.activePlayback == nil,
                  self.awardFlight == nil,
                  self.engine.currentPlayer.isCPU,
                  !self.engine.isGameComplete else {
                return
            }
            if let card = self.engine.chooseCPUCard(),
               let source = self.engine.selectCard(id: card.id) {
                self.activePlayback = PlaybackRequest(source: source)
            }
        }
    }

    func addYouTubeSources() {
        Task {
            await library.addYouTubeEntries(targetPairCount: requiredVideoSourceCount)
        }
    }

    func inviteOnlineFriends() {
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

    func beginOnlineSession() {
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

    func startOnlineHostedGame() {
        guard gameCenter.isHost else {
            gameCenter.setStatus(AppText.t(ja: "ホストがゲームを開始するまで待ってください。", en: "Wait for the host to start the game."))
            return
        }
        guard purchaseManager.isEveryoneBattlePassUnlocked else {
            isShowingOnlinePass = true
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

        cancelGameTasks()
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
        isAwaitingHostResolution = false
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
        updateSynchronizationDeadline()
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

        reevaluateSynchronization()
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
        updateSynchronizationDeadline()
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

        reevaluateSynchronization()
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
        isAwaitingHostResolution = false
        if let pendingOnlineTurnResolution {
            applyOnlineTurnResolution(pendingOnlineTurnResolution)
            return
        }

        guard engine.selectedCount == 2 else {
            continueAfterPlayback()
            return
        }

        guard isOnlineHost else {
            isAwaitingHostResolution = true
            updateSynchronizationDeadline()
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
        isAwaitingHostResolution = false
        pendingOnlineTurnResolution = nil
        updateSynchronizationDeadline()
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
              processedOnlineDisconnectionIDs.insert(disconnection.id).inserted,
              engine.players.contains(where: {
                  $0.gamePlayerID == disconnection.disconnectedGamePlayerID && $0.isConnected
              }) else {
            return
        }

        guard isOnlineHost || disconnection.nextPlayerGamePlayerID != nil else {
            return
        }

        let wasCurrentPlayer = engine.currentPlayer.gamePlayerID == disconnection.disconnectedGamePlayerID
        engine.markPlayerDisconnected(
            gamePlayerID: disconnection.disconnectedGamePlayerID,
            nextPlayerGamePlayerID: isOnlineHost ? nil : disconnection.nextPlayerGamePlayerID
        )
        if wasCurrentPlayer {
            dismissedPlaybackRequest = nil
            activePlayback = nil
            pendingOnlinePlaybackSelectionID = nil
            pendingOnlineTurnResolution = nil
            pendingOnlineSnapshot = nil
            isAwaitingHostResolution = false
        }
        pendingOnlineSelections.removeAll { selection in
            selection.playerGamePlayerID == disconnection.disconnectedGamePlayerID
        }

        if isOnlineHost, disconnection.nextPlayerGamePlayerID == nil {
            let authoritativeDisconnection = OnlinePlayerDisconnection(
                id: disconnection.id,
                matchID: disconnection.matchID,
                disconnectedGamePlayerID: disconnection.disconnectedGamePlayerID,
                nextPlayerGamePlayerID: engine.currentPlayer.gamePlayerID,
                sentAt: disconnection.sentAt
            )
            gameCenter.sendPlayerDisconnection(authoritativeDisconnection)
            sendOnlineSnapshotIfHost()
        }

        if endOnlineMatchIfNotEnoughPlayers() {
            return
        }

        reevaluateSynchronization()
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

        pendingOnlineTurnResolution = nil
        pendingOnlinePlaybackSelectionID = nil
        engine.applyOnlineSnapshot(snapshot)
        isAwaitingHostResolution = engine.selectedCount == 2 && !engine.isGameComplete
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
            let generation = gameGeneration
            let delay = awardDelay
            awardTask?.cancel()
            awardTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.gameGeneration == generation else {
                    return
                }
                self.awardFlight = nil
                self.awardTask = nil
                self.continueAfterPlayback()
            }
        } else {
            continueAfterPlayback()
        }
    }

    private func continueAfterPlayback() {
        updateSynchronizationDeadline()
        guard screen == .game, activePlayback == nil, awardFlight == nil else {
            return
        }
        if activeOnlineMatchID != nil {
            guard pendingHostStateAckID == nil, pendingOnlinePlaybackSelectionID == nil else {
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

    func closeGame() {
        let wasOnline = activeOnlineMatchID != nil
        if wasOnline, !engine.isGameComplete {
            endOnlineSession()
            return
        }
        cancelGameTasks()
        engine.cancelSelectedCards()
        clearOnlineState()
        currentGameHistoryShareText = nil
        screen = .home

        guard wasOnline else {
            return
        }

        gameCenter.setStatus(AppText.t(ja: "ゲームが終了しました。設定を変更して次のゲームを開始できます。", en: "The game ended. Change settings to start the next game."))
    }

    private func endOnlineMatchLocally(message: String) {
        cancelGameTasks()
        engine.cancelSelectedCards()
        gameCenter.disconnectActiveMatch()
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
        isAwaitingHostResolution = false
        onlinePlaybackFinishedBySelection.removeAll()
        onlineStateAckedPlayersByStateID.removeAll()
        updateSynchronizationDeadline()
    }

    func endOnlineSession() {
        endOnlineSession(reason: .hostLeft)
    }

    private func endOnlineSession(reason: OnlineMatchEnd.Reason) {
        if gameCenter.isHost,
           let matchID = gameCenter.activeMatchID,
           let hostGamePlayerID = gameCenter.localGamePlayerID {
            gameCenter.sendMatchEnd(matchID: matchID, hostGamePlayerID: hostGamePlayerID, reason: reason)
        }
        endOnlineMatchLocally(message: message(for: reason))
    }

    func playHistoryEntry(_ entry: QuestionHistoryEntry) {
        guard screen == .home, activePlayback == nil else {
            return
        }
        activePlayback = PlaybackRequest(source: entry.videoSource, isHistoryPlayback: true)
    }

    private func recordCurrentGameHistory() {
        let sources = engine.cards.map(\.source)
        videoStore.setReferences(owner: managedVideoOwner, sources: sources)
        let session = questionHistory.recordGame(sources: sources)
        currentGameHistoryShareText = questionHistory.shareText(for: session)
    }

    var requiredVideoSourceCount: Int {
        cardCount / 2
    }

    var isGameInputDisabled: Bool {
        if activeOnlineMatchID != nil {
            return activePlayback != nil
                || awardFlight != nil
                || pendingOnlinePlaybackSelectionID != nil
                || pendingHostStateAckID != nil
                || isAwaitingHostResolution
                || engine.selectedCount == 2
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

        endOnlineMatchLocally(message: AppText.t(ja: "参加者が1人になったため、オンライン対戦を終了しました。", en: "Only one player remained, so the online match ended."))
        return true
    }

    var onlineBoardStatus: String? {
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
        case .playbackFailed:
            return AppText.t(ja: "動画を再生できないため、オンライン対戦を終了しました。", en: "The online match ended because a video could not be played.")
        case .synchronizationFailed:
            return AppText.t(ja: "同期を完了できないため、オンライン対戦を終了しました。", en: "The online match ended because synchronization could not be completed.")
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
