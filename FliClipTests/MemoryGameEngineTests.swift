import XCTest
@testable import FliClip

@MainActor
final class MemoryGameEngineTests: XCTestCase {
    func testCompetitionRankingKeepsTiedPlayersAtSameRank() {
        let players = [
            Player(name: "A", isCPU: false, score: 3),
            Player(name: "B", isCPU: false, score: 3),
            Player(name: "C", isCPU: false, score: 1),
            Player(name: "D", isCPU: false, score: 0)
        ]

        let rankedPlayers = PlayerRanking.competitionRanks(for: players)

        XCTAssertEqual(rankedPlayers.map(\.rank), [1, 1, 3, 4])
        XCTAssertEqual(rankedPlayers.map(\.player.name), ["A", "B", "C", "D"])
    }

    func testCompetitionRankingHandlesFourWayAndLowerTies() {
        let allTied = [
            Player(name: "A", isCPU: false, score: 2),
            Player(name: "B", isCPU: false, score: 2),
            Player(name: "C", isCPU: false, score: 2),
            Player(name: "D", isCPU: false, score: 2)
        ]
        XCTAssertEqual(PlayerRanking.competitionRanks(for: allTied).map(\.rank), [1, 1, 1, 1])

        let lowerTied = [
            Player(name: "A", isCPU: false, score: 3),
            Player(name: "B", isCPU: false, score: 1),
            Player(name: "C", isCPU: false, score: 1),
            Player(name: "D", isCPU: false, score: 1)
        ]
        XCTAssertEqual(PlayerRanking.competitionRanks(for: lowerTied).map(\.rank), [1, 2, 2, 2])
    }

    func testStartBuildsPairsAndCPUPlayers() {
        let engine = MemoryGameEngine()

        engine.start(
            sources: makeSources(count: 6),
            requestedCardCount: 12,
            humanPlayerCount: 4,
            includeCPU: true,
            cpuStrength: .weak
        )

        XCTAssertEqual(engine.cards.count, 12)
        XCTAssertEqual(engine.players.map(\.name), ["Player 1", "CPU"])
        XCTAssertFalse(engine.players[0].isCPU)
        XCTAssertTrue(engine.players[1].isCPU)
        XCTAssertEqual(engine.currentPlayerIndex, 0)
        XCTAssertFalse(engine.isGameComplete)
        XCTAssertEqual(Dictionary(grouping: engine.cards, by: \.pairKey).values.map(\.count).sorted(), Array(repeating: 2, count: 6))
    }

    func testStartRejectsTooFewSources() {
        let engine = MemoryGameEngine()

        engine.start(
            sources: [makeSource(id: "one")],
            requestedCardCount: 12,
            humanPlayerCount: 3,
            includeCPU: false,
            cpuStrength: .normal
        )

        XCTAssertTrue(engine.cards.isEmpty)
        XCTAssertEqual(engine.players.count, 3)
        XCTAssertTrue(engine.message.contains(AppText.t(ja: "最低2本", en: "At least two")))
    }

    func testMatchingPairIncrementsScoreAndCompletesGame() {
        let engine = MemoryGameEngine()
        engine.start(
            sources: [makeSource(id: "first"), makeSource(id: "second")],
            requestedCardCount: 4,
            humanPlayerCount: 2,
            includeCPU: false,
            cpuStrength: .normal
        )

        for pair in Dictionary(grouping: engine.cards, by: \.pairKey).values {
            XCTAssertNotNil(engine.selectCard(id: pair[0].id))
            XCTAssertNotNil(engine.selectCard(id: pair[1].id))
            let resolution = engine.resolveTurnIfReady()
            XCTAssertEqual(resolution?.matched, true)
        }

        XCTAssertTrue(engine.isGameComplete)
        XCTAssertEqual(engine.players[0].score, 2)
        XCTAssertEqual(engine.currentPlayerIndex, 0)
    }

    func testMismatchedPairAdvancesTurnAndResetsCards() {
        let engine = MemoryGameEngine()
        engine.start(
            sources: makeSources(count: 3),
            requestedCardCount: 6,
            humanPlayerCount: 2,
            includeCPU: false,
            cpuStrength: .normal
        )

        let first = engine.cards[0]
        let second = engine.cards.first { $0.pairKey != first.pairKey }!

        XCTAssertNotNil(engine.selectCard(id: first.id))
        XCTAssertNotNil(engine.selectCard(id: second.id))
        let resolution = engine.resolveTurnIfReady()

        XCTAssertEqual(resolution?.matched, false)
        XCTAssertEqual(engine.currentPlayerIndex, 1)
        XCTAssertEqual(engine.players.map(\.score), [0, 0])
        XCTAssertTrue(engine.cards.allSatisfy { card in
            if case .faceDown = card.state {
                return true
            }
            return false
        })
    }

    func testOnlineStartSortsCardsAndMapsPlayers() {
        let setup = OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: [
                OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
                OnlinePlayer(gamePlayerID: "guest", displayName: "")
            ],
            sources: [
                OnlineVideoSource(sourceID: "source-a", youtubeID: "AAAAABBBBB1", title: "A"),
                OnlineVideoSource(sourceID: "source-b", youtubeID: "AAAAABBBBB2", title: "B")
            ],
            cards: [
                OnlineCard(cardID: "card-2", sourceID: "source-b", pairKey: "source-b", position: 1),
                OnlineCard(cardID: "card-1", sourceID: "source-a", pairKey: "source-a", position: 0)
            ],
            startingPlayerIndex: 1,
            clipDuration: 3,
            createdAt: Date(timeIntervalSince1970: 1)
        )
        let engine = MemoryGameEngine()

        engine.startOnline(setup: setup)

        XCTAssertEqual(engine.cards.map(\.id), ["card-1", "card-2"])
        XCTAssertEqual(engine.players.map(\.name), ["Host", "Player 2"])
        XCTAssertEqual(engine.currentPlayer.gamePlayerID, "guest")
    }

    func testSnapshotRoundTripUpdatesScoresConnectionAndSelection() {
        let setup = OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: [
                OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
                OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")
            ],
            sources: [OnlineVideoSource(sourceID: "source-a", youtubeID: "AAAAABBBBB1", title: "A")],
            cards: [OnlineCard(cardID: "card-1", sourceID: "source-a", pairKey: "source-a", position: 0)],
            startingPlayerIndex: 0,
            clipDuration: 3,
            createdAt: Date(timeIntervalSince1970: 1)
        )
        let engine = MemoryGameEngine()
        engine.startOnline(setup: setup)

        engine.applyOnlineSnapshot(
            OnlineMatchSnapshot(
                id: "snapshot",
                matchID: "match",
                hostGamePlayerID: "host",
                cards: [OnlineCardState(cardID: "card-1", state: .selected)],
                scores: [OnlinePlayerScore(gamePlayerID: "guest", score: 4)],
                connectedPlayerIDs: ["guest"],
                currentPlayerGamePlayerID: "guest",
                isGameComplete: false,
                sentAt: Date(timeIntervalSince1970: 2)
            )
        )

        XCTAssertEqual(engine.currentPlayer.gamePlayerID, "guest")
        XCTAssertEqual(engine.players[0].isConnected, false)
        XCTAssertEqual(engine.players[1].score, 4)
        XCTAssertEqual(engine.selectedIDs, ["card-1"])
    }

    func testSelectCardRejectsInvalidAlreadySelectedAndThirdCard() {
        let engine = MemoryGameEngine()
        engine.start(
            sources: makeSources(count: 3),
            requestedCardCount: 6,
            humanPlayerCount: 2,
            includeCPU: false,
            cpuStrength: .normal
        )

        XCTAssertNil(engine.selectCard(id: "missing"))
        XCTAssertNotNil(engine.selectCard(id: engine.cards[0].id))
        XCTAssertNil(engine.selectCard(id: engine.cards[0].id))
        XCTAssertNotNil(engine.selectCard(id: engine.cards[1].id))
        XCTAssertNil(engine.selectCard(id: engine.cards[2].id))
    }

    func testDisconnectedCurrentPlayerCancelsSelectionAndAdvances() {
        let setup = onlineSetup(
            players: [
                OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
                OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")
            ],
            startingPlayerIndex: 0
        )
        let engine = MemoryGameEngine()
        engine.startOnline(setup: setup)
        XCTAssertNotNil(engine.selectCard(id: "card-1"))

        engine.markPlayerDisconnected(gamePlayerID: "host", nextPlayerGamePlayerID: "guest")

        XCTAssertFalse(engine.players[0].isConnected)
        XCTAssertEqual(engine.currentPlayer.gamePlayerID, "guest")
        XCTAssertTrue(engine.selectedIDs.isEmpty)
        XCTAssertEqual(engine.connectedOnlinePlayerCount, 1)
        XCTAssertTrue(engine.message.contains(AppText.t(ja: "参加者が1人", en: "Only one player")))
    }

    func testDisconnectPreservesOtherPlayersTurnAndSelectionInThreeAndFourPlayerGames() {
        for count in 3...4 {
            let players = (0..<count).map {
                OnlinePlayer(gamePlayerID: "player-\($0)", displayName: "Player \($0)")
            }
            for current in 0..<count {
                for departing in 0..<count where departing != current {
                    for selectedCount in 0...2 {
                        let engine = MemoryGameEngine()
                        engine.startOnline(setup: onlineSetup(players: players, startingPlayerIndex: current))
                        for cardID in ["card-1", "card-3"].prefix(selectedCount) {
                            XCTAssertNotNil(engine.selectCard(id: cardID))
                        }
                        let selectedIDs = engine.selectedIDs
                        let nextAfterDeparting = engine.nextConnectedGamePlayerID(after: players[departing].gamePlayerID)

                        engine.markPlayerDisconnected(
                            gamePlayerID: players[departing].gamePlayerID,
                            nextPlayerGamePlayerID: nextAfterDeparting
                        )

                        XCTAssertEqual(engine.currentPlayerIndex, current)
                        XCTAssertEqual(engine.selectedIDs, selectedIDs)
                        XCTAssertEqual(engine.players.map(\.score), Array(repeating: 0, count: count))
                        XCTAssertFalse(engine.players[departing].isConnected)
                    }
                }
            }
        }
    }

    func testCurrentPlayerDisconnectCancelsSelectionAndIsIdempotent() {
        for count in 3...4 {
            let players = (0..<count).map {
                OnlinePlayer(gamePlayerID: "player-\($0)", displayName: "Player \($0)")
            }
            for current in 0..<count {
                for selectedCount in 0...2 {
                    let engine = MemoryGameEngine()
                    engine.startOnline(setup: onlineSetup(players: players, startingPlayerIndex: current))
                    for cardID in ["card-1", "card-3"].prefix(selectedCount) {
                        XCTAssertNotNil(engine.selectCard(id: cardID))
                    }

                    engine.markPlayerDisconnected(gamePlayerID: players[current].gamePlayerID, nextPlayerGamePlayerID: nil)
                    let nextIndex = (current + 1) % count
                    XCTAssertEqual(engine.currentPlayerIndex, nextIndex)
                    XCTAssertTrue(engine.selectedIDs.isEmpty)
                    XCTAssertEqual(engine.availableCards.count, engine.cards.count)

                    engine.markPlayerDisconnected(
                        gamePlayerID: players[current].gamePlayerID,
                        nextPlayerGamePlayerID: players[(nextIndex + 1) % count].gamePlayerID
                    )
                    XCTAssertEqual(engine.currentPlayerIndex, nextIndex)
                }
            }
        }
    }

    func testDisconnectedSpectatorCannotReceiveCurrentPlayersPairScore() {
        let engine = MemoryGameEngine()
        engine.startOnline(setup: onlineSetup(players: [
            OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
            OnlinePlayer(gamePlayerID: "guest-b", displayName: "B"),
            OnlinePlayer(gamePlayerID: "guest-c", displayName: "C")
        ]))
        XCTAssertNotNil(engine.selectCard(id: "card-1"))
        engine.markPlayerDisconnected(
            gamePlayerID: "guest-b",
            nextPlayerGamePlayerID: engine.nextConnectedGamePlayerID(after: "guest-b")
        )
        XCTAssertNotNil(engine.selectCard(id: "card-2"))
        XCTAssertEqual(engine.resolveTurnIfReady()?.playerIndex, 0)
        XCTAssertEqual(engine.players.map(\.score), [1, 0, 0])
    }

    func testNextConnectedGamePlayerIDWrapsAround() {
        let engine = MemoryGameEngine()
        engine.startOnline(
            setup: onlineSetup(
                players: [
                    OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
                    OnlinePlayer(gamePlayerID: "guest", displayName: "Guest"),
                    OnlinePlayer(gamePlayerID: "third", displayName: "Third")
                ],
                startingPlayerIndex: 0
            )
        )
        engine.markPlayerDisconnected(gamePlayerID: "guest", nextPlayerGamePlayerID: nil)

        XCTAssertEqual(engine.nextConnectedGamePlayerID(after: "host"), "third")
        XCTAssertEqual(engine.nextConnectedGamePlayerID(after: "third"), "host")
        XCTAssertEqual(engine.nextConnectedGamePlayerID(after: nil), "host")
    }

    func testApplyOnlineTurnResolutionUpdatesCardsScoresAndCompletion() {
        let engine = MemoryGameEngine()
        engine.startOnline(setup: onlineSetup(players: [
            OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
            OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")
        ]))

        let resolution = OnlineTurnResolution(
            id: "resolution",
            matchID: "match",
            resolvingPlayerGamePlayerID: "host",
            selectedCardIDs: ["card-1", "card-2"],
            matched: true,
            scores: [OnlinePlayerScore(gamePlayerID: "host", score: 1)],
            nextPlayerGamePlayerID: "guest",
            isGameComplete: true,
            resolvedAt: Date(timeIntervalSince1970: 3)
        )

        let localResolution = engine.applyOnlineTurnResolution(resolution)

        XCTAssertEqual(localResolution?.matched, true)
        XCTAssertEqual(engine.players[0].score, 1)
        XCTAssertEqual(engine.currentPlayer.gamePlayerID, "guest")
        XCTAssertTrue(engine.isGameComplete)
        XCTAssertTrue(engine.cards.prefix(2).allSatisfy { card in
            if case .matched = card.state {
                return true
            }
            return false
        })
    }

    func testContainsCardsAndCPUChoiceGuards() {
        let engine = MemoryGameEngine()
        engine.start(
            sources: makeSources(count: 2),
            requestedCardCount: 4,
            humanPlayerCount: 2,
            includeCPU: false,
            cpuStrength: .normal
        )

        XCTAssertTrue(engine.containsCards(ids: engine.cards.map(\.id)))
        XCTAssertFalse(engine.containsCards(ids: engine.cards.map(\.id) + ["missing"]))
        XCTAssertNil(engine.chooseCPUCard())
    }

    func testCPUChoosesAvailableCardOnItsTurn() {
        let engine = MemoryGameEngine()
        engine.start(
            sources: makeSources(count: 3),
            requestedCardCount: 6,
            humanPlayerCount: 1,
            includeCPU: true,
            cpuStrength: .strong
        )
        let first = engine.cards[0]
        let second = engine.cards.first { $0.pairKey != first.pairKey }!

        XCTAssertNotNil(engine.selectCard(id: first.id))
        XCTAssertEqual(engine.selectedCount, 1)
        XCTAssertNotNil(engine.selectCard(id: second.id))
        let resolution = engine.resolveTurnIfReady()
        XCTAssertNotNil(resolution?.id)

        XCTAssertEqual(engine.currentPlayer.name, "CPU")
        XCTAssertNotNil(engine.chooseCPUCard())
        XCTAssertEqual(engine.availableCards.count, 6)
    }

    func testMakeOnlineSnapshotSerializesCardStatesScoresAndConnections() {
        let engine = MemoryGameEngine()
        engine.startOnline(
            setup: onlineSetup(
                players: [
                    OnlinePlayer(gamePlayerID: "host", displayName: "Host"),
                    OnlinePlayer(gamePlayerID: "guest", displayName: "Guest")
                ],
                startingPlayerIndex: 0
            )
        )
        XCTAssertNotNil(engine.selectCard(id: "card-1"))
        engine.markPlayerDisconnected(gamePlayerID: "guest", nextPlayerGamePlayerID: nil)

        let snapshot = engine.makeOnlineSnapshot(matchID: "match", hostGamePlayerID: "host")

        XCTAssertEqual(snapshot.matchID, "match")
        XCTAssertEqual(snapshot.hostGamePlayerID, "host")
        XCTAssertEqual(snapshot.currentPlayerGamePlayerID, "host")
        XCTAssertEqual(snapshot.connectedPlayerIDs, ["host"])
        XCTAssertEqual(snapshot.cards.first { $0.cardID == "card-1" }?.state, .selected)
        XCTAssertEqual(snapshot.scores, [
            OnlinePlayerScore(gamePlayerID: "host", score: 0),
            OnlinePlayerScore(gamePlayerID: "guest", score: 0)
        ])
    }

    private func makeSources(count: Int) -> [VideoSource] {
        (0..<count).map { makeSource(id: "video-\($0)") }
    }

    private func makeSource(id: String) -> VideoSource {
        .youtube(id: String(id.suffix(11)).padding(toLength: 11, withPad: "A", startingAt: 0), title: id)
    }

    private func onlineSetup(
        players: [OnlinePlayer],
        startingPlayerIndex: Int = 0
    ) -> OnlineMatchSetupPayload {
        OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: "match",
            hostGamePlayerID: "host",
            players: players,
            sources: [
                OnlineVideoSource(sourceID: "source-a", youtubeID: "AAAAABBBBB1", title: "A"),
                OnlineVideoSource(sourceID: "source-b", youtubeID: "AAAAABBBBB2", title: "B")
            ],
            cards: [
                OnlineCard(cardID: "card-1", sourceID: "source-a", pairKey: "source-a", position: 0),
                OnlineCard(cardID: "card-2", sourceID: "source-a", pairKey: "source-a", position: 1),
                OnlineCard(cardID: "card-3", sourceID: "source-b", pairKey: "source-b", position: 2),
                OnlineCard(cardID: "card-4", sourceID: "source-b", pairKey: "source-b", position: 3)
            ],
            startingPlayerIndex: startingPlayerIndex,
            clipDuration: 3,
            createdAt: Date(timeIntervalSince1970: 1)
        )
    }
}
