import Combine
import XCTest
@testable import FliClip

@MainActor
final class GameSessionCoordinatorTests: XCTestCase {
    private var environment: MediaTestEnvironment!

    override func setUpWithError() throws {
        try super.setUpWithError()
        environment = try MediaTestEnvironment()
    }

    override func tearDown() {
        environment.cleanUp()
        environment = nil
        super.tearDown()
    }

    func testBurstPlaybackCompletionsAndAcknowledgementsAreNotCoalesced() throws {
        for count in 3...4 {
            let (game, transport) = makeGame(playerCount: count)
            try finishSelection("card-1", game: game, transport: transport, playerCount: count)
            XCTAssertFalse(game.isGameInputDisabled)

            try finishSelection("card-3", game: game, transport: transport, playerCount: count)
            let resolution = try XCTUnwrap(transport.resolutions.last)
            XCTAssertEqual(transport.resolutions.count, 1)
            XCTAssertEqual(game.engine.currentPlayer.gamePlayerID, "guest-1")
            for index in 1..<count {
                transport.subject.send(.stateAcknowledged(OnlineStateAcknowledgement(
                    id: "ack-\(index)",
                    matchID: "match",
                    stateID: resolution.id,
                    playerGamePlayerID: "guest-\(index)",
                    acknowledgedAt: Date()
                )))
            }

            transport.subject.send(.cardSelected(OnlineCardSelection(
                id: "next-selection",
                matchID: "match",
                cardID: "card-2",
                playerGamePlayerID: "guest-1",
                selectedAt: Date()
            )))
            XCTAssertEqual(game.activePlayback?.onlineSelection?.id, "next-selection")
            XCTAssertEqual(transport.resolutions.count, 1)
        }
    }

    func testLastUnfinishedPlayerDisconnectReleasesPlaybackGate() throws {
        for disconnectFirst in [false, true] {
            let (game, transport) = makeGame()
            game.playCard(try XCTUnwrap(game.engine.cards.first { $0.id == "card-1" }))
            let request = try XCTUnwrap(game.activePlayback)
            let selection = try XCTUnwrap(request.onlineSelection)
            game.closePlayback(request.id)
            game.playbackDidDismiss()
            XCTAssertTrue(game.isGameInputDisabled)

            if disconnectFirst {
                disconnect("guest-2", transport: transport)
            }
            transport.subject.send(.playbackFinished(finished(selection, playerID: "guest-1")))
            if !disconnectFirst {
                disconnect("guest-2", transport: transport)
            }

            XCTAssertFalse(game.isGameInputDisabled)
            XCTAssertEqual(game.engine.currentPlayer.gamePlayerID, "host")
            XCTAssertEqual(game.engine.selectedIDs, ["card-1"])
            game.playCard(try XCTUnwrap(game.engine.cards.first { $0.id == "card-2" }))
            XCTAssertEqual(game.activePlayback?.onlineSelection?.cardID, "card-2")
        }
    }

    func testCurrentPlayerDisconnectDismissesTheirPlaybackAndDoesNotResolveTheirCards() throws {
        let (game, transport) = makeGame(startingPlayerIndex: 1)
        transport.subject.send(.cardSelected(OnlineCardSelection(
            id: "departing-selection", matchID: "match", cardID: "card-1",
            playerGamePlayerID: "guest-1", selectedAt: Date()
        )))
        XCTAssertNotNil(game.activePlayback)
        disconnect("guest-1", transport: transport)
        game.playbackDidDismiss()

        XCTAssertNil(game.activePlayback)
        XCTAssertTrue(game.engine.selectedIDs.isEmpty)
        XCTAssertEqual(game.engine.currentPlayer.gamePlayerID, "guest-2")
        XCTAssertTrue(transport.resolutions.isEmpty)
    }

    func testLastMissingAcknowledgementDisconnectReleasesHostGate() throws {
        let (game, transport) = makeGame()
        try finishSelection("card-1", game: game, transport: transport, playerCount: 3)
        try finishSelection("card-3", game: game, transport: transport, playerCount: 3)
        let resolution = try XCTUnwrap(transport.resolutions.last)
        transport.subject.send(.stateAcknowledged(OnlineStateAcknowledgement(
            id: "remaining-ack", matchID: "match", stateID: resolution.id,
            playerGamePlayerID: "guest-1", acknowledgedAt: Date()
        )))
        disconnect("guest-2", transport: transport)
        transport.subject.send(.cardSelected(OnlineCardSelection(
            id: "next-after-disconnect", matchID: "match", cardID: "card-2",
            playerGamePlayerID: "guest-1", selectedAt: Date()
        )))
        XCTAssertEqual(game.activePlayback?.onlineSelection?.id, "next-after-disconnect")
        XCTAssertEqual(transport.resolutions.count, 1)
    }

    func testQueuedSelectionSurvivesSnapshotWhileAwardIsAnimating() async throws {
        let (game, transport) = makeGame(localID: "guest-2")
        for cardID in ["card-1", "card-2"] {
            let selection = OnlineCardSelection(
                id: "remote-\(cardID)", matchID: "match", cardID: cardID,
                playerGamePlayerID: "host", selectedAt: Date()
            )
            transport.subject.send(.cardSelected(selection))
            let request = try XCTUnwrap(game.activePlayback)
            game.closePlayback(request.id)
            game.playbackDidDismiss()
            transport.subject.send(.playbackFinished(finished(selection, playerID: "host")))
            transport.subject.send(.playbackFinished(finished(selection, playerID: "guest-1")))
        }
        transport.subject.send(.turnResolved(OnlineTurnResolution(
            id: "matched-resolution", matchID: "match", resolvingPlayerGamePlayerID: "host",
            selectedCardIDs: ["card-1", "card-2"], matched: true,
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: 1)],
            nextPlayerGamePlayerID: "host", isGameComplete: false, resolvedAt: Date()
        )))
        XCTAssertNotNil(game.awardFlight)
        transport.subject.send(.stateSnapshot(game.engine.makeOnlineSnapshot(
            matchID: "match", hostGamePlayerID: "host"
        )))
        transport.subject.send(.cardSelected(OnlineCardSelection(
            id: "next-after-award", matchID: "match", cardID: "card-3",
            playerGamePlayerID: "host", selectedAt: Date()
        )))
        XCTAssertNil(game.activePlayback)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(game.activePlayback?.onlineSelection?.id, "next-after-award")
    }

    func testHostAndGuestBackDuringGameDisconnectButCompletedGameKeepsLobby() {
        for localID in ["host", "guest-1"] {
            let (game, transport) = makeGame(localID: localID)
            game.closeGame()
            XCTAssertEqual(game.screen, .home)
            XCTAssertFalse(game.isOnlineSessionActive)
            XCTAssertNil(game.activeOnlineMatchID)
            XCTAssertEqual(transport.disconnectCount, 1)
            XCTAssertEqual(transport.ends.count, localID == "host" ? 1 : 0)
        }

        let (completed, transport) = makeGame()
        for ids in [["card-1", "card-2"], ["card-3", "card-4"]] {
            for id in ids {
                XCTAssertNotNil(completed.engine.selectCard(id: id))
            }
            XCTAssertNotNil(completed.engine.resolveTurnIfReady())
        }
        completed.closeGame()
        XCTAssertEqual(completed.screen, .home)
        XCTAssertTrue(completed.isOnlineSessionActive)
        XCTAssertEqual(transport.disconnectCount, 0)
        XCTAssertTrue(transport.ends.isEmpty)

        transport.subject.send(.setup(setup(createdAt: Date(timeIntervalSince1970: 2))))
        XCTAssertEqual(completed.screen, .game)
        XCTAssertFalse(completed.engine.isGameComplete)
    }

    func testCPUWorkIsCancelledWhenLeavingAndCannotAffectAnotherGame() async throws {
        let (game, _) = makeGame(startOnline: false)
        startCPUPosition(game)
        game.runCPUIfNeeded()
        XCTAssertTrue(game.isRunningCPUTurn)
        game.closeGame()
        game.engine.start(
            sources: [.youtube(id: "AAAAABBBBB1", title: "A"), .youtube(id: "AAAAABBBBB2", title: "B")],
            requestedCardCount: 4, humanPlayerCount: 2, includeCPU: false, cpuStrength: .normal
        )
        game.screen = .game
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(game.activePlayback)
        XCTAssertTrue(game.engine.selectedIDs.isEmpty)
        XCTAssertFalse(game.isRunningCPUTurn)
    }

    func testHistoryDismissalDoesNotResolveAnOldGame() throws {
        let (game, _) = makeGame(startOnline: false)
        startCPUPosition(game)
        game.screen = .home
        let before = game.engine.players.map(\.score)
        let entry = QuestionHistoryEntry(
            id: UUID(), source: .youtube(id: "AAAAABBBBB1", title: "History"), playedAt: Date()
        )
        game.playHistoryEntry(entry)
        let request = try XCTUnwrap(game.activePlayback)
        game.closePlayback(request.id)
        game.playbackDidDismiss()
        XCTAssertEqual(game.engine.players.map(\.score), before)
        XCTAssertFalse(game.isRunningCPUTurn)
    }

    func testSynchronizationTimeoutEndsExplicitlyWithoutScoring() async throws {
        let (game, transport) = makeGame(timeout: .milliseconds(30))
        game.playCard(try XCTUnwrap(game.engine.cards.first))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(game.screen, .home)
        XCTAssertNotNil(game.errorMessage)
        XCTAssertNil(game.activePlayback)
        XCTAssertEqual(transport.ends.last?.reason, .synchronizationFailed)
        XCTAssertEqual(game.engine.players.map(\.score), [0, 0, 0])
    }

    func testOldSynchronizationDeadlineCannotEndANewGame() async throws {
        let (game, transport) = makeGame(timeout: .milliseconds(30))
        game.playCard(try XCTUnwrap(game.engine.cards.first))
        game.closeGame()
        transport.subject.send(.setup(setup(createdAt: Date(timeIntervalSince1970: 2))))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(game.screen, .game)
        XCTAssertNil(game.errorMessage)
        XCTAssertEqual(transport.disconnectCount, 1)
    }

    func testFailedVideoEndsGameAndNeverSendsPlaybackSuccess() throws {
        let (game, transport) = makeGame()
        game.playCard(try XCTUnwrap(game.engine.cards.first))
        let request = try XCTUnwrap(game.activePlayback)
        game.playbackDidFail(request.id, message: "Unreadable video")
        game.playbackDidDismiss()
        XCTAssertEqual(game.screen, .home)
        XCTAssertEqual(game.errorMessage, "Unreadable video")
        XCTAssertTrue(transport.playbackFinishes.isEmpty)
        XCTAssertTrue(transport.resolutions.isEmpty)
        XCTAssertEqual(transport.ends.last?.reason, .playbackFailed)
    }

    func testSelectionSendFailureCannotLeaveAnUnpublishedSelection() throws {
        let (game, transport) = makeGame()
        transport.rejectSelections = true
        game.playCard(try XCTUnwrap(game.engine.cards.first))
        XCTAssertEqual(game.screen, .home)
        XCTAssertTrue(game.engine.selectedIDs.isEmpty)
        XCTAssertNotNil(game.errorMessage)
    }

    func testHostCannotStartAnotherGameWithoutCurrentEntitlement() {
        let (game, transport) = makeGame()
        game.startOnlineHostedGame()
        XCTAssertTrue(game.isShowingOnlinePass)
        XCTAssertEqual(transport.setupSendCount, 0)
        XCTAssertEqual(transport.disconnectCount, 0)
    }

    private func startCPUPosition(_ game: GameSessionCoordinator) {
        game.engine.start(
            sources: [.youtube(id: "AAAAABBBBB1", title: "A"), .youtube(id: "AAAAABBBBB2", title: "B")],
            requestedCardCount: 4, humanPlayerCount: 2, includeCPU: true, cpuStrength: .normal
        )
        let first = game.engine.cards[0]
        let second = game.engine.cards.first { $0.pairKey != first.pairKey }!
        XCTAssertNotNil(game.engine.selectCard(id: first.id))
        XCTAssertNotNil(game.engine.selectCard(id: second.id))
        XCTAssertNotNil(game.engine.resolveTurnIfReady())
        game.screen = .game
    }

    private func finishSelection(
        _ cardID: String, game: GameSessionCoordinator,
        transport: MockOnlineGameTransport, playerCount: Int
    ) throws {
        game.playCard(try XCTUnwrap(game.engine.cards.first { $0.id == cardID }))
        let request = try XCTUnwrap(game.activePlayback)
        let selection = try XCTUnwrap(request.onlineSelection)
        game.closePlayback(request.id)
        game.playbackDidDismiss()
        for index in 1..<playerCount {
            transport.subject.send(.playbackFinished(finished(selection, playerID: "guest-\(index)")))
        }
    }

    private func finished(_ selection: OnlineCardSelection, playerID: String) -> OnlinePlaybackFinished {
        OnlinePlaybackFinished(
            id: UUID().uuidString, matchID: "match", selectionID: selection.id,
            cardID: selection.cardID, playerGamePlayerID: playerID, finishedAt: Date()
        )
    }

    private func disconnect(_ playerID: String, transport: MockOnlineGameTransport) {
        transport.subject.send(.playerDisconnected(OnlinePlayerDisconnection(
            id: UUID().uuidString, matchID: "match", disconnectedGamePlayerID: playerID,
            nextPlayerGamePlayerID: nil, sentAt: Date()
        )))
    }

    private func makeGame(
        playerCount: Int = 3, localID: String = "host", startingPlayerIndex: Int = 0,
        startOnline: Bool = true, timeout: Duration = .seconds(60)
    ) -> (GameSessionCoordinator, MockOnlineGameTransport) {
        let transport = MockOnlineGameTransport(localID: localID)
        let game = GameSessionCoordinator(
            library: VideoLibrary(mediaStore: environment.mediaStore),
            engine: MemoryGameEngine(),
            purchaseManager: PurchaseManager(startAutomatically: false),
            gameCenter: transport,
            questionHistory: QuestionHistoryStore(defaults: environment.defaults, mediaStore: environment.mediaStore),
            cpuDelay: .milliseconds(30),
            awardDelay: .milliseconds(30),
            synchronizationTimeout: timeout,
            videoStore: environment.mediaStore
        )
        if startOnline {
            transport.subject.send(.setup(setup(playerCount: playerCount, startingPlayerIndex: startingPlayerIndex)))
        }
        return (game, transport)
    }

    private func setup(
        playerCount: Int = 3, startingPlayerIndex: Int = 0,
        createdAt: Date = Date(timeIntervalSince1970: 1)
    ) -> OnlineMatchSetupPayload {
        OnlineMatchSetupPayload(
            schemaVersion: 1, matchID: "match", hostGamePlayerID: "host",
            players: (0..<playerCount).map {
                OnlinePlayer(gamePlayerID: $0 == 0 ? "host" : "guest-\($0)", displayName: "Player \($0)")
            },
            sources: [
                OnlineVideoSource(sourceID: "a", youtubeID: "AAAAABBBBB1", title: "A"),
                OnlineVideoSource(sourceID: "b", youtubeID: "AAAAABBBBB2", title: "B")
            ],
            cards: [
                OnlineCard(cardID: "card-1", sourceID: "a", pairKey: "a", position: 0),
                OnlineCard(cardID: "card-2", sourceID: "a", pairKey: "a", position: 1),
                OnlineCard(cardID: "card-3", sourceID: "b", pairKey: "b", position: 2),
                OnlineCard(cardID: "card-4", sourceID: "b", pairKey: "b", position: 3)
            ],
            startingPlayerIndex: startingPlayerIndex, clipDuration: 3, createdAt: createdAt
        )
    }
}

@MainActor
private final class MockOnlineGameTransport: OnlineGameTransport {
    let subject = PassthroughSubject<OnlineMatchMessage, Never>()
    var events: AnyPublisher<OnlineMatchMessage, Never> { subject.eraseToAnyPublisher() }
    let localGamePlayerID: String?
    var activeMatchID: String? = "match"
    var isHost: Bool { localGamePlayerID == "host" }
    var resolutions: [OnlineTurnResolution] = []
    var playbackFinishes: [OnlineCardSelection] = []
    var ends: [OnlineMatchEnd] = []
    var disconnectCount = 0
    var setupSendCount = 0
    var rejectSelections = false

    init(localID: String) { localGamePlayerID = localID }
    func setStatus(_ message: String) {}
    func inviteFriends() {}
    func findNearbyPlayers() {}
    func beginSession() -> [OnlinePlayer]? { nil }
    func sendGameSetup(sources: [VideoSource], cardCount: Int, clipDuration: Double) {
        setupSendCount += 1
    }
    func sendCardSelection(cardID: String, matchID: String) -> OnlineCardSelection? {
        guard !rejectSelections, let localGamePlayerID else { return nil }
        return OnlineCardSelection(
            id: UUID().uuidString, matchID: matchID, cardID: cardID,
            playerGamePlayerID: localGamePlayerID, selectedAt: Date()
        )
    }
    func sendPlaybackFinished(selection: OnlineCardSelection) { playbackFinishes.append(selection) }
    func sendStateAcknowledgement(matchID: String, stateID: String) {}
    func sendTurnResolution(_ resolution: OnlineTurnResolution) { resolutions.append(resolution) }
    func sendPlayerDisconnection(_ disconnection: OnlinePlayerDisconnection) {}
    func sendMatchSnapshot(_ snapshot: OnlineMatchSnapshot) {}
    func requestMatchResync(matchID: String, reason: String) {}
    func sendMatchEnd(matchID: String, hostGamePlayerID: String, reason: OnlineMatchEnd.Reason) {
        ends.append(OnlineMatchEnd(
            id: UUID().uuidString, matchID: matchID, hostGamePlayerID: hostGamePlayerID,
            reason: reason, endedAt: Date()
        ))
    }
    func disconnectActiveMatch() {
        disconnectCount += 1
        activeMatchID = nil
    }
}
