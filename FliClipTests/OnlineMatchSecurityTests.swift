import XCTest
@testable import FliClip

final class OnlineMatchSecurityTests: XCTestCase {
    func testValidSetupMessagePassesValidation() throws {
        let setup = validSetup()
        let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.setup(setup))

        let decoded = try OnlineMatchSecurity.decodeMessage(
            from: data,
            activeMatchID: "match",
            senderGamePlayerID: "host",
            knownHostGamePlayerID: nil
        )

        XCTAssertEqual(decoded, .setup(setup))
    }

    func testSetupUsesOwnMatchIDBeforeActiveOnlineMatchExists() throws {
        var setup = validSetup()
        setup = OnlineMatchSetupPayload(
            schemaVersion: setup.schemaVersion,
            matchID: UUID().uuidString,
            hostGamePlayerID: setup.hostGamePlayerID,
            players: setup.players,
            sources: setup.sources,
            cards: setup.cards,
            startingPlayerIndex: setup.startingPlayerIndex,
            clipDuration: setup.clipDuration,
            createdAt: setup.createdAt
        )
        let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.setup(setup))

        let decoded = try OnlineMatchSecurity.decodeMessage(
            from: data,
            activeMatchID: "game-center-description-is-not-the-fliclip-id",
            senderGamePlayerID: "host",
            knownHostGamePlayerID: "host"
        )

        XCTAssertEqual(decoded, .setup(setup))
    }

    func testSetupRequiresKnownHostWhenInviteSenderIsKnown() {
        XCTAssertFalse(
            OnlineMatchMessage.setup(validSetup()).isValid(
                senderGamePlayerID: "host",
                knownHostGamePlayerID: "different-host"
            )
        )
    }

    func testSetupRejectsInvalidYouTubeID() {
        var setup = validSetup()
        setup = OnlineMatchSetupPayload(
            schemaVersion: setup.schemaVersion,
            matchID: setup.matchID,
            hostGamePlayerID: setup.hostGamePlayerID,
            players: setup.players,
            sources: [
                OnlineVideoSource(sourceID: "source-a", youtubeID: "not-valid", title: "A"),
                setup.sources[1]
            ],
            cards: setup.cards,
            startingPlayerIndex: setup.startingPlayerIndex,
            clipDuration: setup.clipDuration,
            createdAt: setup.createdAt
        )

        XCTAssertFalse(OnlineMatchMessage.setup(setup).isValid(senderGamePlayerID: "host"))
    }

    func testSetupRejectsDuplicateCardsAndBadPositions() {
        let setup = OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: validPlayers(),
            sources: validSources(),
            cards: [
                OnlineCard(cardID: "card-a1", sourceID: "youtube:AAAAABBBBB1", pairKey: "youtube:AAAAABBBBB1", position: 0),
                OnlineCard(cardID: "card-a1", sourceID: "youtube:AAAAABBBBB1", pairKey: "youtube:AAAAABBBBB1", position: 0),
                OnlineCard(cardID: "card-b1", sourceID: "youtube:AAAAABBBBB2", pairKey: "youtube:AAAAABBBBB2", position: 2),
                OnlineCard(cardID: "card-b2", sourceID: "youtube:AAAAABBBBB2", pairKey: "youtube:AAAAABBBBB2", position: 3)
            ],
            startingPlayerIndex: 0,
            clipDuration: 5,
            createdAt: Date(timeIntervalSince1970: 1)
        )

        XCTAssertFalse(OnlineMatchMessage.setup(setup).isValid(senderGamePlayerID: "host"))
    }

    func testSetupRejectsSenderMismatch() {
        XCTAssertFalse(OnlineMatchMessage.setup(validSetup()).isValid(senderGamePlayerID: "guest"))
    }

    func testCardSelectionRequiresSenderToMatchPlayer() {
        let selection = OnlineCardSelection(
            id: "selection",
            matchID: "match",
            cardID: "card-a1",
            playerGamePlayerID: "guest",
            selectedAt: Date(timeIntervalSince1970: 2)
        )

        XCTAssertTrue(OnlineMatchMessage.cardSelected(selection).isValid(activeMatchID: "match", senderGamePlayerID: "guest"))
        XCTAssertFalse(OnlineMatchMessage.cardSelected(selection).isValid(activeMatchID: "match", senderGamePlayerID: "host"))
    }

    func testPlaybackFinishedRequiresSenderToMatchPlayer() {
        let finished = OnlinePlaybackFinished(
            id: "finished",
            matchID: "match",
            selectionID: "selection",
            cardID: "card-a1",
            playerGamePlayerID: "guest",
            finishedAt: Date(timeIntervalSince1970: 2)
        )

        XCTAssertTrue(OnlineMatchMessage.playbackFinished(finished).isValid(activeMatchID: "match", senderGamePlayerID: "guest"))
        XCTAssertFalse(OnlineMatchMessage.playbackFinished(finished).isValid(activeMatchID: "match", senderGamePlayerID: "host"))
    }

    func testStateAcknowledgementRequiresSenderToMatchPlayer() {
        let acknowledgement = OnlineStateAcknowledgement(
            id: "acknowledgement",
            matchID: "match",
            stateID: "resolution",
            playerGamePlayerID: "guest",
            acknowledgedAt: Date(timeIntervalSince1970: 2)
        )

        XCTAssertTrue(OnlineMatchMessage.stateAcknowledged(acknowledgement).isValid(activeMatchID: "match", senderGamePlayerID: "guest"))
        XCTAssertFalse(OnlineMatchMessage.stateAcknowledged(acknowledgement).isValid(activeMatchID: "match", senderGamePlayerID: "host"))
    }

    func testSessionStartedRequiresHostSender() {
        let sessionStarted = OnlineSessionStarted(
            id: "session",
            matchID: "match",
            hostGamePlayerID: "host",
            playerCount: 2,
            startedAt: Date(timeIntervalSince1970: 2)
        )

        XCTAssertTrue(
            OnlineMatchMessage.sessionStarted(sessionStarted).isValid(
                activeMatchID: "match",
                senderGamePlayerID: "host",
                knownHostGamePlayerID: "host"
            )
        )
        XCTAssertFalse(
            OnlineMatchMessage.sessionStarted(sessionStarted).isValid(
                activeMatchID: "match",
                senderGamePlayerID: "guest",
                knownHostGamePlayerID: "host"
            )
        )
    }

    func testHostOnlyMessagesRequireKnownHostSender() {
        let snapshot = OnlineMatchSnapshot(
            id: "snapshot",
            matchID: "match",
            hostGamePlayerID: "host",
            cards: [OnlineCardState(cardID: "card-a1", state: .faceDown)],
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: 1)],
            connectedPlayerIDs: ["host", "guest"],
            currentPlayerGamePlayerID: "host",
            isGameComplete: false,
            sentAt: Date(timeIntervalSince1970: 3)
        )

        XCTAssertTrue(
            OnlineMatchMessage.stateSnapshot(snapshot).isValid(
                activeMatchID: "match",
                senderGamePlayerID: "host",
                knownHostGamePlayerID: "host"
            )
        )
        XCTAssertFalse(
            OnlineMatchMessage.stateSnapshot(snapshot).isValid(
                activeMatchID: "match",
                senderGamePlayerID: "guest",
                knownHostGamePlayerID: "host"
            )
        )
    }

    func testOversizedPayloadIsRejectedBeforeDecode() {
        XCTAssertThrowsError(
            try OnlineMatchSecurity.decodeMessage(
                from: Data(repeating: 0, count: OnlineMatchSecurity.maxPayloadBytes + 1),
                activeMatchID: "match",
                senderGamePlayerID: "host",
                knownHostGamePlayerID: "host"
            )
        ) { error in
            XCTAssertEqual(error as? OnlineMatchValidationError, .payloadTooLarge)
        }
    }

    func testSnapshotRejectsNegativeScoresAndControlCharacters() {
        let snapshot = OnlineMatchSnapshot(
            id: "snapshot",
            matchID: "match",
            hostGamePlayerID: "host",
            cards: [OnlineCardState(cardID: "card-a1\u{0001}", state: .faceDown)],
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: -1)],
            connectedPlayerIDs: ["host", "guest"],
            currentPlayerGamePlayerID: "host",
            isGameComplete: false,
            sentAt: Date(timeIntervalSince1970: 4)
        )

        XCTAssertFalse(
            OnlineMatchMessage.stateSnapshot(snapshot).isValid(
                activeMatchID: "match",
                senderGamePlayerID: "host",
                knownHostGamePlayerID: "host"
            )
        )
    }

    private func validSetup() -> OnlineMatchSetupPayload {
        OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: validPlayers(),
            sources: validSources(),
            cards: [
                OnlineCard(cardID: "card-a1", sourceID: "youtube:AAAAABBBBB1", pairKey: "youtube:AAAAABBBBB1", position: 0),
                OnlineCard(cardID: "card-a2", sourceID: "youtube:AAAAABBBBB1", pairKey: "youtube:AAAAABBBBB1", position: 1),
                OnlineCard(cardID: "card-b1", sourceID: "youtube:AAAAABBBBB2", pairKey: "youtube:AAAAABBBBB2", position: 2),
                OnlineCard(cardID: "card-b2", sourceID: "youtube:AAAAABBBBB2", pairKey: "youtube:AAAAABBBBB2", position: 3)
            ],
            startingPlayerIndex: 0,
            clipDuration: 5,
            createdAt: Date(timeIntervalSince1970: 1)
        )
    }

    private func validPlayers() -> [OnlinePlayer] {
        [
            OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
            OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")
        ]
    }

    private func validSources() -> [OnlineVideoSource] {
        [
            OnlineVideoSource(sourceID: "youtube:AAAAABBBBB1", youtubeID: "AAAAABBBBB1", title: "A"),
            OnlineVideoSource(sourceID: "youtube:AAAAABBBBB2", youtubeID: "AAAAABBBBB2", title: "B")
        ]
    }
}
