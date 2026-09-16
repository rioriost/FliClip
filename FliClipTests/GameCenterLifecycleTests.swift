import Combine
import GameKit
import XCTest
@testable import FliClip

@MainActor
final class GameCenterLifecycleTests: XCTestCase {
    private let host = OnlinePlayer(gamePlayerID: "host", displayName: "Host")
    private let guest = OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")

    func testFailedSessionStartPreservesLobbyAndRetriesTheSameStart() throws {
        let service = GameCenterService(localPlayerProvider: { self.host })
        let connection = LifecycleTestConnection(remotePlayers: [guest])
        service.configure(connection: connection, asHost: true)
        var events: [OnlineMatchMessage] = []
        let subscription = service.events.sink { message in
            events.append(message)
            if case let .sessionStarted(started) = message {
                XCTAssertEqual(service.activeMatchID, started.matchID)
                XCTAssertEqual(service.receivedSessionStarted, started)
                XCTAssertTrue(service.isHost)
            }
        }
        defer { subscription.cancel() }
        connection.shouldFailSend = true

        XCTAssertNil(service.beginSession())
        XCTAssertNil(service.activeMatchID)
        XCTAssertTrue(service.canStartSession)
        XCTAssertEqual(connection.finishMatchmakingCount, 0)
        XCTAssertTrue(service.statusMessage?.contains("injected send failure") == true)
        XCTAssertTrue(events.isEmpty)

        connection.shouldFailSend = false
        XCTAssertEqual(service.beginSession(), [host, guest])
        XCTAssertNotNil(service.activeMatchID)
        XCTAssertEqual(connection.finishMatchmakingCount, 1)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(connection.attemptedMessages.count, 2)
        XCTAssertEqual(
            try JSONDecoder.fliClipOnline.decode(OnlineMatchMessage.self, from: connection.attemptedMessages[0]),
            try JSONDecoder.fliClipOnline.decode(OnlineMatchMessage.self, from: connection.attemptedMessages[1])
        )

        XCTAssertEqual(service.beginSession(), [host, guest])
        XCTAssertEqual(connection.attemptedMessages.count, 2)
        XCTAssertEqual(connection.finishMatchmakingCount, 1)
        XCTAssertEqual(events.count, 1)
    }

    func testAnotherInviteCannotChangeAnActiveHostEvenAfterCancellation() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let connection = LifecycleTestConnection(remotePlayers: [host])
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "current")

        XCTAssertFalse(service.prepareInvitation(from: "another-host"))
        service.cancelPendingMatchmaking()
        let acknowledgement = makeAcknowledgement(matchID: "current")
        service.receive(
            try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.stateAcknowledged(acknowledgement)),
            from: host,
            in: connection
        )
        let resolution = OnlineTurnResolution(
            id: "resolution", matchID: "current", resolvingPlayerGamePlayerID: "host",
            selectedCardIDs: ["a", "b"], matched: false,
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: 0)],
            nextPlayerGamePlayerID: "guest", isGameComplete: false, resolvedAt: Date()
        )
        service.receive(
            try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.turnResolved(resolution)),
            from: host,
            in: connection
        )

        XCTAssertEqual(service.receivedStateAcknowledgement?.id, acknowledgement.id)
        XCTAssertEqual(service.receivedTurnResolution?.id, resolution.id)
        XCTAssertEqual(service.activeMatchID, "current")
        XCTAssertTrue(service.hasActiveMatch)
        XCTAssertEqual(connection.disconnectCount, 0)
    }

    func testCancelledInvitationDoesNotPinTheNextSessionsHost() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        XCTAssertTrue(service.prepareInvitation(from: "cancelled-host"))
        service.cancelPendingMatchmaking()
        XCTAssertNil(service.activeMatchID)
        XCTAssertFalse(service.hasActiveMatch)
        XCTAssertTrue(service.prepareInvitation(from: host.gamePlayerID))

        let connection = LifecycleTestConnection(remotePlayers: [host])
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "new-session")
        XCTAssertEqual(service.receivedSessionStarted?.hostGamePlayerID, host.gamePlayerID)
        XCTAssertEqual(service.activeMatchID, "new-session")
    }

    func testOldConnectionDataDisconnectionAndFailureCannotMutateNewConnection() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let oldConnection = LifecycleTestConnection(remotePlayers: [host], expectedPlayerCount: 3)
        service.configure(connection: oldConnection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: oldConnection, matchID: "old-session")

        let newConnection = LifecycleTestConnection(remotePlayers: [host])
        service.configure(connection: newConnection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: newConnection, matchID: "new-session")
        let status = service.statusMessage
        let acknowledgement = makeAcknowledgement(matchID: "new-session")
        let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.stateAcknowledged(acknowledgement))

        service.receive(data, from: host, in: oldConnection)
        service.playerConnectionChanged(host, state: .disconnected, in: oldConnection)
        service.playerConnectionChanged(host, state: .connected, in: oldConnection)
        service.connectionFailed(in: oldConnection, error: LifecycleTestError.sendFailed)

        XCTAssertNil(service.receivedStateAcknowledgement)
        XCTAssertNil(service.receivedMatchEnd)
        XCTAssertEqual(service.activeMatchID, "new-session")
        XCTAssertEqual(service.statusMessage, status)
        XCTAssertEqual(service.sessionPlayerCount, 2)
        XCTAssertEqual(service.expectedPlayerCount, 0)
        XCTAssertTrue(service.hasActiveMatch)
        XCTAssertEqual(oldConnection.disconnectCount, 1)
        XCTAssertEqual(newConnection.disconnectCount, 0)

        service.receive(data, from: host, in: newConnection)
        XCTAssertEqual(service.receivedStateAcknowledgement?.id, acknowledgement.id)
    }

    func testHostDisconnectClearsConnectionAndKeepsItsTerminationEvent() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let connection = LifecycleTestConnection(remotePlayers: [host], expectedPlayerCount: 1)
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "ended-session")

        service.playerConnectionChanged(host, state: .disconnected, in: connection)
        service.playerConnectionChanged(host, state: .connected, in: connection)

        XCTAssertFalse(service.hasActiveMatch)
        XCTAssertNil(service.activeMatchID)
        XCTAssertNil(service.receivedSessionStarted)
        XCTAssertEqual(service.sessionPlayerCount, 0)
        XCTAssertEqual(service.expectedPlayerCount, 0)
        XCTAssertEqual(service.receivedMatchEnd?.matchID, "ended-session")
        XCTAssertEqual(service.receivedMatchEnd?.reason, .hostDisconnected)
        XCTAssertEqual(connection.disconnectCount, 1)
        XCTAssertTrue(service.prepareInvitation(from: host.gamePlayerID))
    }

    func testConnectionFailureEndsOnlyTheCurrentSession() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let connection = LifecycleTestConnection(remotePlayers: [host])
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "failed-session")

        service.connectionFailed(in: connection, error: LifecycleTestError.sendFailed)

        XCTAssertFalse(service.hasActiveMatch)
        XCTAssertNil(service.activeMatchID)
        XCTAssertEqual(service.receivedMatchEnd?.matchID, "failed-session")
        XCTAssertEqual(connection.disconnectCount, 1)
    }

    func testFreeGuestAndUnstartedHostBothHaveSessionControls() {
        for asHost in [false, true] {
            let service = GameCenterService(localPlayerProvider: { self.guest })
            service.configure(connection: LifecycleTestConnection(remotePlayers: [host]), asHost: asHost)
            let purchases = PurchaseManager(currentEntitlements: { [] }, startAutomatically: false)
            let panel = OnlineBattlePanel(
                purchaseManager: purchases, gameCenter: service, isSessionActive: false,
                canStartOnlineGame: false, onInviteFriends: {}, onBeginSession: {},
                onStartOnlineGame: {}, onEndSession: {}, onShowPaywall: {}
            )
            XCTAssertTrue(panel.showsSessionControls)
            XCTAssertTrue(panel.isSessionStartDisabled)
            XCTAssertFalse(purchases.isEveryoneBattlePassUnlocked)
        }
    }

    func testPurchasedHostCanStartAnotherGameInTheSameSession() async {
        let service = GameCenterService(localPlayerProvider: { self.host })
        let connection = LifecycleTestConnection(remotePlayers: [guest])
        service.configure(connection: connection, asHost: true)
        XCTAssertNotNil(service.beginSession())
        let matchID = service.activeMatchID
        let purchases = PurchaseManager(
            currentEntitlements: {
                [BattlePassEntitlement(transactionID: 1, productID: PurchaseManager.everyoneBattlePassProductID)]
            },
            startAutomatically: false
        )
        await purchases.refreshPurchasedProducts()
        let panel = OnlineBattlePanel(
            purchaseManager: purchases, gameCenter: service, isSessionActive: true,
            canStartOnlineGame: true, onInviteFriends: {}, onBeginSession: {},
            onStartOnlineGame: {}, onEndSession: {}, onShowPaywall: {}
        )

        XCTAssertTrue(panel.showsSessionControls)
        XCTAssertFalse(panel.isSessionStartDisabled)
        XCTAssertEqual(service.activeMatchID, matchID)
        XCTAssertEqual(connection.disconnectCount, 0)
    }

    func testEventPublisherDeliversEveryBurstAcknowledgementAndPlaybackCompletion() throws {
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let connection = LifecycleTestConnection(remotePlayers: [host])
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "burst")
        var delivered: [OnlineMatchMessage] = []
        let subscription = service.events.sink { delivered.append($0) }
        defer { subscription.cancel() }
        var sent: [OnlineMatchMessage] = []

        for index in 0..<4 {
            sent.append(.stateAcknowledged(OnlineStateAcknowledgement(
                id: "ack-\(index)", matchID: "burst", stateID: "state",
                playerGamePlayerID: host.gamePlayerID, acknowledgedAt: Date(timeIntervalSince1970: 1)
            )))
            sent.append(.playbackFinished(OnlinePlaybackFinished(
                id: "finished-\(index)", matchID: "burst", selectionID: "selection", cardID: "card",
                playerGamePlayerID: host.gamePlayerID, finishedAt: Date(timeIntervalSince1970: 1)
            )))
        }
        for message in sent {
            service.receive(try JSONEncoder.fliClipOnline.encode(message), from: host, in: connection)
        }

        XCTAssertEqual(delivered, sent)
    }

    func testLocalSetupEventsPreserveRematchesAndFollowStateMutation() {
        let service = GameCenterService(localPlayerProvider: { self.host })
        let connection = LifecycleTestConnection(remotePlayers: [guest])
        service.configure(connection: connection, asHost: true)
        XCTAssertNotNil(service.beginSession())
        let matchID = service.activeMatchID
        var setups: [OnlineMatchSetupPayload] = []
        let subscription = service.events.sink { message in
            guard case let .setup(setup) = message else {
                XCTFail("Expected only setup events")
                return
            }
            setups.append(setup)
            XCTAssertEqual(service.activeMatchID, setup.matchID)
            XCTAssertEqual(service.receivedSetup, setup)
            XCTAssertTrue(service.isHost)
        }
        defer { subscription.cancel() }
        let sources: [VideoSource] = [
            .youtube(id: "AAAAABBBBB1", title: "A"),
            .youtube(id: "AAAAABBBBB2", title: "B")
        ]

        service.sendGameSetup(sources: sources, cardCount: 4, clipDuration: 5)
        service.sendGameSetup(sources: sources, cardCount: 4, clipDuration: 5)

        XCTAssertEqual(setups.count, 2)
        XCTAssertTrue(setups.allSatisfy { $0.matchID == matchID })
        XCTAssertNotEqual(setups.first?.cards, setups.last?.cards)
        XCTAssertEqual(connection.disconnectCount, 0)
    }

    func testSynthesizedDisconnectAndEndEventsFollowConnectionMutation() throws {
        let other = OnlinePlayer(gamePlayerID: "other", displayName: "Other")
        let service = GameCenterService(localPlayerProvider: { self.guest })
        let connection = LifecycleTestConnection(remotePlayers: [host, other])
        service.configure(connection: connection, asHost: false, hostGamePlayerID: host.gamePlayerID)
        try startGuestSession(service, connection: connection, matchID: "disconnects")
        var events: [OnlineMatchMessage] = []
        let subscription = service.events.sink { message in
            events.append(message)
            switch message {
            case let .playerDisconnected(disconnection):
                XCTAssertTrue(service.hasActiveMatch)
                XCTAssertEqual(service.activeMatchID, disconnection.matchID)
                XCTAssertEqual(service.receivedPlayerDisconnection, disconnection)
            case let .matchEnded(ended):
                XCTAssertFalse(service.hasActiveMatch)
                XCTAssertNil(service.activeMatchID)
                XCTAssertEqual(service.sessionPlayerCount, 0)
                XCTAssertEqual(service.receivedMatchEnd, ended)
            default:
                XCTFail("Unexpected event")
            }
        }
        defer { subscription.cancel() }

        service.playerConnectionChanged(other, state: .disconnected, in: connection)
        service.playerConnectionChanged(host, state: .disconnected, in: connection)
        service.playerConnectionChanged(host, state: .disconnected, in: connection)
        service.connectionFailed(in: connection, error: LifecycleTestError.sendFailed)

        XCTAssertEqual(events.count, 2)
    }

    private func startGuestSession(
        _ service: GameCenterService,
        connection: LifecycleTestConnection,
        matchID: String
    ) throws {
        let started = OnlineSessionStarted(
            id: UUID().uuidString, matchID: matchID, hostGamePlayerID: host.gamePlayerID,
            playerCount: 2, startedAt: Date()
        )
        service.receive(
            try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.sessionStarted(started)),
            from: host,
            in: connection
        )
    }

    private func makeAcknowledgement(matchID: String) -> OnlineStateAcknowledgement {
        OnlineStateAcknowledgement(
            id: UUID().uuidString, matchID: matchID, stateID: "state",
            playerGamePlayerID: host.gamePlayerID, acknowledgedAt: Date()
        )
    }
}

@MainActor
private final class LifecycleTestConnection: GameCenterMatchConnection {
    var gameKitMatch: GKMatch? { nil }
    var remotePlayers: [OnlinePlayer]
    var expectedPlayerCount: Int
    var shouldFailSend = false
    private(set) var attemptedMessages: [Data] = []
    private(set) var finishMatchmakingCount = 0
    private(set) var disconnectCount = 0

    init(remotePlayers: [OnlinePlayer], expectedPlayerCount: Int = 0) {
        self.remotePlayers = remotePlayers
        self.expectedPlayerCount = expectedPlayerCount
    }

    func send(_ data: Data) throws {
        attemptedMessages.append(data)
        if shouldFailSend {
            throw LifecycleTestError.sendFailed
        }
    }

    func finishMatchmaking() {
        finishMatchmakingCount += 1
    }

    func disconnect() {
        disconnectCount += 1
    }
}

private enum LifecycleTestError: LocalizedError {
    case sendFailed

    var errorDescription: String? { "injected send failure" }
}
