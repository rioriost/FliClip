import Combine
import Foundation

@MainActor
protocol OnlineGameTransport: AnyObject {
    var events: AnyPublisher<OnlineMatchMessage, Never> { get }
    var localGamePlayerID: String? { get }
    var activeMatchID: String? { get }
    var isHost: Bool { get }

    func setStatus(_ message: String)
    func inviteFriends()
    func findNearbyPlayers()
    func beginSession() -> [OnlinePlayer]?
    func sendGameSetup(sources: [VideoSource], cardCount: Int, clipDuration: Double)
    func sendCardSelection(cardID: String, matchID: String) -> OnlineCardSelection?
    func sendPlaybackFinished(selection: OnlineCardSelection)
    func sendStateAcknowledgement(matchID: String, stateID: String)
    func sendTurnResolution(_ resolution: OnlineTurnResolution)
    func sendPlayerDisconnection(_ disconnection: OnlinePlayerDisconnection)
    func sendMatchSnapshot(_ snapshot: OnlineMatchSnapshot)
    func requestMatchResync(matchID: String, reason: String)
    func sendMatchEnd(matchID: String, hostGamePlayerID: String, reason: OnlineMatchEnd.Reason)
    func disconnectActiveMatch()
}
