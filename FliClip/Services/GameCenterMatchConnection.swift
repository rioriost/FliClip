import Foundation
import GameKit

@MainActor
protocol GameCenterMatchConnection: AnyObject {
    var gameKitMatch: GKMatch? { get }
    var remotePlayers: [OnlinePlayer] { get }
    var expectedPlayerCount: Int { get }

    func send(_ data: Data) throws
    func finishMatchmaking()
    func disconnect()
}

@MainActor
final class GameKitMatchConnection: GameCenterMatchConnection {
    private let match: GKMatch

    init(match: GKMatch) {
        self.match = match
    }

    var gameKitMatch: GKMatch? { match }

    var remotePlayers: [OnlinePlayer] {
        match.players.map {
            OnlinePlayer(gamePlayerID: $0.gamePlayerID, displayName: $0.displayName)
        }
    }

    var expectedPlayerCount: Int { match.expectedPlayerCount }

    func send(_ data: Data) throws {
        try match.sendData(toAllPlayers: data, with: .reliable)
    }

    func finishMatchmaking() {
        GKMatchmaker.shared().finishMatchmaking(for: match)
    }

    func disconnect() {
        match.delegate = nil
        match.disconnect()
    }
}
