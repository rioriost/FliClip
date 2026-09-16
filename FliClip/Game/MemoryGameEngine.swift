import Foundation
import SwiftUI

struct Player: Identifiable, Hashable {
    let id = UUID()
    var name: String
    var isCPU: Bool
    var gamePlayerID: String?
    var isConnected: Bool = true
    var score: Int = 0
}

enum CPUStrength: Int, CaseIterable, Identifiable {
    case weak
    case normal
    case strong

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .weak:
            return AppText.t(ja: "弱", en: "Easy")
        case .normal:
            return AppText.t(ja: "中", en: "Normal")
        case .strong:
            return AppText.t(ja: "強", en: "Hard")
        }
    }

    var memoryRate: Double {
        switch self {
        case .weak:
            return 0.30
        case .normal:
            return 0.50
        case .strong:
            return 0.70
        }
    }
}

struct GameCard: Identifiable, Hashable {
    enum State: Hashable {
        case faceDown
        case selected(order: Int)
        case matched
    }

    let id: String
    let source: VideoSource
    let pairKey: String
    var state: State = .faceDown

    init(id: String = UUID().uuidString, source: VideoSource, pairKey: String, state: State = .faceDown) {
        self.id = id
        self.source = source
        self.pairKey = pairKey
        self.state = state
    }
}

struct TurnResolution: Identifiable, Hashable {
    let id = UUID()
    let playerIndex: Int
    let matched: Bool
    let selectedCardIDs: [GameCard.ID]
}

@MainActor
final class MemoryGameEngine: ObservableObject {
    @Published private(set) var cards: [GameCard] = []
    @Published private(set) var players: [Player] = [
        Player(name: "Player 1", isCPU: false),
        Player(name: "Player 2", isCPU: false)
    ]
    @Published private(set) var currentPlayerIndex = 0
    @Published private(set) var message = AppText.t(ja: "動画ソースを追加してゲームを開始してください。", en: "Add video sources to start.")
    @Published private(set) var isGameComplete = false

    private var selectedCardIDs: [GameCard.ID] = []
    private var cpuRememberedPairKeysByCardID: [GameCard.ID: String] = [:]
    private var cpuMemoryRate = CPUStrength.normal.memoryRate

    var currentPlayer: Player {
        players[currentPlayerIndex]
    }

    var selectedCount: Int {
        selectedCardIDs.count
    }

    var selectedIDs: [GameCard.ID] {
        selectedCardIDs
    }

    var availableCards: [GameCard] {
        cards.filter { card in
            if case .faceDown = card.state {
                return true
            }
            return false
        }
    }

    var connectedOnlinePlayerCount: Int {
        players.filter { !$0.isCPU && $0.isConnected && $0.gamePlayerID != nil }.count
    }

    func containsCards(ids: [GameCard.ID]) -> Bool {
        let cardIDs = Set(cards.map(\.id))
        return ids.allSatisfy { id in
            cardIDs.contains(id)
        }
    }

    func start(
        sources: [VideoSource],
        requestedCardCount: Int,
        humanPlayerCount: Int,
        includeCPU: Bool,
        cpuStrength: CPUStrength
    ) {
        let normalizedCount = max(4, requestedCardCount - requestedCardCount % 2)
        let pairCount = min(sources.count, normalizedCount / 2)
        guard pairCount >= 2 else {
            cards = []
            selectedCardIDs = []
            cpuRememberedPairKeysByCardID = [:]
            cpuMemoryRate = cpuStrength.memoryRate
            isGameComplete = false
            message = AppText.t(ja: "最低2本の動画ソースが必要です。", en: "At least two video sources are required.")
            currentPlayerIndex = 0
            configurePlayers(humanPlayerCount: humanPlayerCount, includeCPU: includeCPU)
            return
        }

        let selectedSources = Array(sources.shuffled().prefix(pairCount))
        cards = selectedSources.flatMap { source in
            [
                GameCard(source: source, pairKey: source.id),
                GameCard(source: source, pairKey: source.id)
            ]
        }.shuffled()
        selectedCardIDs = []
        cpuRememberedPairKeysByCardID = [:]
        cpuMemoryRate = cpuStrength.memoryRate
        currentPlayerIndex = 0
        isGameComplete = false
        configurePlayers(humanPlayerCount: humanPlayerCount, includeCPU: includeCPU)
        message = AppText.t(ja: "\(currentPlayer.name) の番です。", en: "\(currentPlayer.name)'s turn.")
    }

    func startOnline(setup: OnlineMatchSetupPayload) {
        let sourcesByID = Dictionary(
            uniqueKeysWithValues: setup.sources.map { source in
                (
                    source.sourceID,
                    VideoSource.youtube(id: source.youtubeID, title: source.title)
                )
            }
        )

        cards = setup.cards
            .sorted { $0.position < $1.position }
            .compactMap { card in
                guard let source = sourcesByID[card.sourceID] else {
                    return nil
                }
                return GameCard(id: card.cardID, source: source, pairKey: card.pairKey)
            }

        selectedCardIDs = []
        cpuRememberedPairKeysByCardID = [:]
        cpuMemoryRate = CPUStrength.normal.memoryRate
        currentPlayerIndex = min(max(setup.startingPlayerIndex, 0), max(setup.players.count - 1, 0))
        isGameComplete = false
        players = setup.players.enumerated().map { index, player in
            Player(
                name: player.displayName.isEmpty ? "Player \(index + 1)" : player.displayName,
                isCPU: false,
                gamePlayerID: player.gamePlayerID
            )
        }
        message = players.isEmpty
            ? AppText.t(ja: "オンライン対戦を開始しました。", en: "Online match started.")
            : AppText.t(ja: "\(currentPlayer.name) の番です。", en: "\(currentPlayer.name)'s turn.")
    }

    func selectCard(id: GameCard.ID) -> VideoSource? {
        guard selectedCardIDs.count < 2,
              let index = cards.firstIndex(where: { $0.id == id }) else {
            return nil
        }

        guard case .faceDown = cards[index].state else {
            return nil
        }

        let order = selectedCardIDs.count + 1
        cards[index].state = .selected(order: order)
        selectedCardIDs.append(id)
        rememberCardForCPUIfNeeded(id: id, pairKey: cards[index].pairKey)
        message = AppText.t(ja: "\(currentPlayer.name) が\(order)枚目を選択しました。", en: "\(currentPlayer.name) picked card \(order).")
        return cards[index].source
    }

    func resolveTurnIfReady() -> TurnResolution? {
        guard selectedCardIDs.count == 2 else {
            return nil
        }

        let firstID = selectedCardIDs[0]
        let secondID = selectedCardIDs[1]
        guard let firstIndex = cards.firstIndex(where: { $0.id == firstID }),
              let secondIndex = cards.firstIndex(where: { $0.id == secondID }) else {
            let invalidSelection = selectedCardIDs
            selectedCardIDs = []
            return TurnResolution(playerIndex: currentPlayerIndex, matched: false, selectedCardIDs: invalidSelection)
        }

        let resolvingPlayerIndex = currentPlayerIndex
        let resolvingSelectedCardIDs = selectedCardIDs
        var matched = false
        if cards[firstIndex].pairKey == cards[secondIndex].pairKey {
            cards[firstIndex].state = .matched
            cards[secondIndex].state = .matched
            players[currentPlayerIndex].score += 1
            message = AppText.t(ja: "\(currentPlayer.name) がペアを取りました。", en: "\(currentPlayer.name) found a pair.")
            matched = true
        } else {
            cards[firstIndex].state = .faceDown
            cards[secondIndex].state = .faceDown
            advanceToNextConnectedPlayer()
            message = AppText.t(ja: "\(currentPlayer.name) の番です。", en: "\(currentPlayer.name)'s turn.")
        }

        selectedCardIDs = []
        isGameComplete = cards.allSatisfy { card in
            if case .matched = card.state {
                return true
            }
            return false
        }

        if isGameComplete {
            let highScore = players.map(\.score).max() ?? 0
            let winners = players.filter { $0.score == highScore }.map(\.name).joined(separator: " / ")
            message = AppText.t(ja: "ゲーム終了: \(winners) の勝利です。", en: "Game over: \(winners) won.")
        }

        return TurnResolution(playerIndex: resolvingPlayerIndex, matched: matched, selectedCardIDs: resolvingSelectedCardIDs)
    }

    func markPlayerDisconnected(gamePlayerID: String, nextPlayerGamePlayerID: String?) {
        guard let disconnectedIndex = players.firstIndex(where: { $0.gamePlayerID == gamePlayerID }),
              players[disconnectedIndex].isConnected else {
            return
        }

        players[disconnectedIndex].isConnected = false
        if disconnectedIndex == currentPlayerIndex {
            cancelSelectedCards()
            if let nextPlayerGamePlayerID,
               let nextIndex = players.firstIndex(where: {
                   $0.gamePlayerID == nextPlayerGamePlayerID && $0.isConnected
               }) {
                currentPlayerIndex = nextIndex
            } else {
                advanceToNextConnectedPlayer()
            }
        }

        if connectedOnlinePlayerCount < 2, players.contains(where: { $0.gamePlayerID != nil }) {
            message = AppText.t(ja: "参加者が1人になったため、オンライン対戦を終了します。", en: "Only one player remains. Ending the online match.")
        } else {
            message = AppText.t(
                ja: "\(players[disconnectedIndex].name) が退出しました。\(currentPlayer.name) の番です。",
                en: "\(players[disconnectedIndex].name) left. \(currentPlayer.name)'s turn."
            )
        }
    }

    func nextConnectedGamePlayerID(after gamePlayerID: String?) -> String? {
        guard let gamePlayerID,
              let index = players.firstIndex(where: { $0.gamePlayerID == gamePlayerID }) else {
            return players.first { $0.isConnected }?.gamePlayerID
        }
        return nextConnectedPlayerIndex(after: index).flatMap { players[$0].gamePlayerID }
    }

    func applyOnlineTurnResolution(_ resolution: OnlineTurnResolution) -> TurnResolution? {
        let resolvingPlayerIndex = players.firstIndex { player in
            player.gamePlayerID == resolution.resolvingPlayerGamePlayerID
        } ?? currentPlayerIndex

        for cardID in resolution.selectedCardIDs {
            guard let index = cards.firstIndex(where: { $0.id == cardID }) else {
                continue
            }
            cards[index].state = resolution.matched ? .matched : .faceDown
        }

        for score in resolution.scores {
            guard let index = players.firstIndex(where: { $0.gamePlayerID == score.gamePlayerID }) else {
                continue
            }
            players[index].score = score.score
        }

        selectedCardIDs = []
        isGameComplete = resolution.isGameComplete

        if let nextPlayerGamePlayerID = resolution.nextPlayerGamePlayerID,
           let nextIndex = players.firstIndex(where: { $0.gamePlayerID == nextPlayerGamePlayerID }) {
            currentPlayerIndex = nextIndex
        }

        if isGameComplete {
            let highScore = players.map(\.score).max() ?? 0
            let winners = players.filter { $0.score == highScore }.map(\.name).joined(separator: " / ")
            message = AppText.t(ja: "ゲーム終了: \(winners) の勝利です。", en: "Game over: \(winners) won.")
        } else if resolution.matched {
            message = AppText.t(ja: "\(players[resolvingPlayerIndex].name) がペアを取りました。", en: "\(players[resolvingPlayerIndex].name) found a pair.")
        } else {
            message = AppText.t(ja: "\(currentPlayer.name) の番です。", en: "\(currentPlayer.name)'s turn.")
        }

        return TurnResolution(
            playerIndex: resolvingPlayerIndex,
            matched: resolution.matched,
            selectedCardIDs: resolution.selectedCardIDs
        )
    }

    func makeOnlineSnapshot(matchID: String, hostGamePlayerID: String) -> OnlineMatchSnapshot {
        OnlineMatchSnapshot(
            id: UUID().uuidString,
            matchID: matchID,
            hostGamePlayerID: hostGamePlayerID,
            cards: cards.map { card in
                OnlineCardState(cardID: card.id, state: card.onlineState)
            },
            scores: players.compactMap { player in
                guard let gamePlayerID = player.gamePlayerID else {
                    return nil
                }
                return OnlinePlayerScore(gamePlayerID: gamePlayerID, score: player.score)
            },
            connectedPlayerIDs: players.compactMap { player in
                player.isConnected ? player.gamePlayerID : nil
            },
            currentPlayerGamePlayerID: currentPlayer.gamePlayerID,
            isGameComplete: isGameComplete,
            sentAt: Date()
        )
    }

    func applyOnlineSnapshot(_ snapshot: OnlineMatchSnapshot) {
        let statesByCardID = Dictionary(uniqueKeysWithValues: snapshot.cards.map { ($0.cardID, $0.state) })
        for index in cards.indices {
            guard let state = statesByCardID[cards[index].id] else {
                continue
            }
            cards[index].state = state.gameCardState
        }

        let connectedPlayerIDs = Set(snapshot.connectedPlayerIDs)
        for index in players.indices {
            if let gamePlayerID = players[index].gamePlayerID {
                players[index].isConnected = connectedPlayerIDs.contains(gamePlayerID)
            }
        }

        for score in snapshot.scores {
            guard let index = players.firstIndex(where: { $0.gamePlayerID == score.gamePlayerID }) else {
                continue
            }
            players[index].score = score.score
        }

        if let currentPlayerGamePlayerID = snapshot.currentPlayerGamePlayerID,
           let currentIndex = players.firstIndex(where: { $0.gamePlayerID == currentPlayerGamePlayerID }) {
            currentPlayerIndex = currentIndex
        }

        selectedCardIDs = cards.compactMap { card in
            if case .selected = card.state {
                return card.id
            }
            return nil
        }
        isGameComplete = snapshot.isGameComplete
        message = isGameComplete
            ? AppText.t(ja: "オンライン対戦が終了しました。", en: "Online match finished.")
            : AppText.t(ja: "\(currentPlayer.name) の番です。", en: "\(currentPlayer.name)'s turn.")
    }

    func chooseCPUCard() -> GameCard? {
        guard currentPlayer.isCPU else {
            return nil
        }

        if selectedCardIDs.count == 1,
           let firstID = selectedCardIDs.first,
           let firstPairKey = cpuRememberedPairKeysByCardID[firstID],
           let knownPair = availableCards.first(where: { card in
               card.pairKey == firstPairKey && cpuRememberedPairKeysByCardID[card.id] == firstPairKey
           }) {
            return knownPair
        }

        if selectedCardIDs.isEmpty,
           let knownPair = rememberedAvailablePair() {
            return knownPair.randomElement()
        }

        return availableCards.randomElement()
    }

    private func rememberCardForCPUIfNeeded(id: GameCard.ID, pairKey: String) {
        guard cpuRememberedPairKeysByCardID[id] == nil else {
            return
        }

        if Double.random(in: 0..<1) < cpuMemoryRate {
            cpuRememberedPairKeysByCardID[id] = pairKey
        }
    }

    private func rememberedAvailablePair() -> [GameCard]? {
        let rememberedCards = availableCards.filter { card in
            cpuRememberedPairKeysByCardID[card.id] == card.pairKey
        }
        let grouped = Dictionary(grouping: rememberedCards, by: \.pairKey)
        return grouped.values.first { $0.count >= 2 }
    }

    private func advanceToNextConnectedPlayer() {
        if let nextIndex = nextConnectedPlayerIndex(after: currentPlayerIndex) {
            currentPlayerIndex = nextIndex
        }
    }

    func cancelSelectedCards() {
        for cardID in selectedCardIDs {
            guard let index = cards.firstIndex(where: { $0.id == cardID }) else {
                continue
            }
            cards[index].state = .faceDown
        }
        selectedCardIDs = []
    }

    private func nextConnectedPlayerIndex(after index: Int) -> Int? {
        guard !players.isEmpty else {
            return nil
        }

        for offset in 1...players.count {
            let candidateIndex = (index + offset) % players.count
            if players[candidateIndex].isConnected {
                return candidateIndex
            }
        }
        return nil
    }

    private func configurePlayers(humanPlayerCount: Int, includeCPU: Bool) {
        let safeHumanCount = min(max(humanPlayerCount, 1), 4)
        var configured = (1...safeHumanCount).map { number in
            Player(name: "Player \(number)", isCPU: false)
        }
        if includeCPU {
            configured = [Player(name: "Player 1", isCPU: false), Player(name: "CPU", isCPU: true)]
        }
        players = configured
    }
}

private extension GameCard {
    var onlineState: OnlineCardState.State {
        switch state {
        case .faceDown:
            return .faceDown
        case .selected:
            return .selected
        case .matched:
            return .matched
        }
    }
}

private extension OnlineCardState.State {
    var gameCardState: GameCard.State {
        switch self {
        case .faceDown:
            return .faceDown
        case .selected:
            return .selected(order: 1)
        case .matched:
            return .matched
        }
    }
}
