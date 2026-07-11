import XCTest
@testable import FliClip

final class OnlineMatchModelsTests: XCTestCase {
    func testSetupMessageCodableRoundTrip() throws {
        let setup = OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: [OnlinePlayer(gamePlayerID: "host", displayName: "Host")],
            sources: [OnlineVideoSource(sourceID: "source", youtubeID: "AAAAABBBBB1", title: "Title")],
            cards: [OnlineCard(cardID: "card", sourceID: "source", pairKey: "source", position: 0)],
            startingPlayerIndex: 0,
            clipDuration: 5,
            createdAt: Date(timeIntervalSince1970: 1)
        )

        let decoded = try roundTrip(OnlineMatchMessage.setup(setup))

        XCTAssertEqual(decoded, .setup(setup))
    }

    func testTurnResolutionMessageCodableRoundTrip() throws {
        let resolution = OnlineTurnResolution(
            id: "resolution",
            matchID: "match",
            resolvingPlayerGamePlayerID: "host",
            selectedCardIDs: ["first", "second"],
            matched: true,
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: 1)],
            nextPlayerGamePlayerID: "guest",
            isGameComplete: false,
            resolvedAt: Date(timeIntervalSince1970: 2)
        )

        let decoded = try roundTrip(OnlineMatchMessage.turnResolved(resolution))

        XCTAssertEqual(decoded, .turnResolved(resolution))
    }

    func testSnapshotMessageCodableRoundTrip() throws {
        let snapshot = OnlineMatchSnapshot(
            id: "snapshot",
            matchID: "match",
            hostGamePlayerID: "host",
            cards: [
                OnlineCardState(cardID: "first", state: .selected),
                OnlineCardState(cardID: "second", state: .matched)
            ],
            scores: [OnlinePlayerScore(gamePlayerID: "guest", score: 2)],
            connectedPlayerIDs: ["host", "guest"],
            currentPlayerGamePlayerID: "guest",
            isGameComplete: true,
            sentAt: Date(timeIntervalSince1970: 3)
        )

        let decoded = try roundTrip(OnlineMatchMessage.stateSnapshot(snapshot))

        XCTAssertEqual(decoded, .stateSnapshot(snapshot))
    }

    func testOtherMessagesCodableRoundTrip() throws {
        let messages: [OnlineMatchMessage] = [
            .cardSelected(
                OnlineCardSelection(
                    id: "selection",
                    matchID: "match",
                    cardID: "card",
                    playerGamePlayerID: "host",
                    selectedAt: Date(timeIntervalSince1970: 4)
                )
            ),
            .sessionStarted(
                OnlineSessionStarted(
                    id: "session",
                    matchID: "match",
                    hostGamePlayerID: "host",
                    playerCount: 2,
                    startedAt: Date(timeIntervalSince1970: 8)
                )
            ),
            .playbackFinished(
                OnlinePlaybackFinished(
                    id: "playback",
                    matchID: "match",
                    selectionID: "selection",
                    cardID: "card",
                    playerGamePlayerID: "guest",
                    finishedAt: Date(timeIntervalSince1970: 9)
                )
            ),
            .stateAcknowledged(
                OnlineStateAcknowledgement(
                    id: "acknowledgement",
                    matchID: "match",
                    stateID: "resolution",
                    playerGamePlayerID: "guest",
                    acknowledgedAt: Date(timeIntervalSince1970: 10)
                )
            ),
            .matchEnded(
                OnlineMatchEnd(
                    id: "end",
                    matchID: "match",
                    hostGamePlayerID: "host",
                    reason: .hostLeft,
                    endedAt: Date(timeIntervalSince1970: 5)
                )
            ),
            .playerDisconnected(
                OnlinePlayerDisconnection(
                    id: "disconnect",
                    matchID: "match",
                    disconnectedGamePlayerID: "guest",
                    nextPlayerGamePlayerID: "host",
                    sentAt: Date(timeIntervalSince1970: 6)
                )
            ),
            .resyncRequested(
                OnlineResyncRequest(
                    id: "resync",
                    matchID: "match",
                    requesterGamePlayerID: "guest",
                    reason: "test",
                    sentAt: Date(timeIntervalSince1970: 7)
                )
            )
        ]

        for message in messages {
            XCTAssertEqual(try roundTrip(message), message)
        }
    }

    private func roundTrip(_ message: OnlineMatchMessage) throws -> OnlineMatchMessage {
        let data = try JSONEncoder().encode(message)
        return try JSONDecoder().decode(OnlineMatchMessage.self, from: data)
    }
}
