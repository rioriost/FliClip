import Foundation

struct OnlineMatchSetupPayload: Codable, Hashable {
    let schemaVersion: Int
    let matchID: String
    let hostGamePlayerID: String
    let players: [OnlinePlayer]
    let sources: [OnlineVideoSource]
    let cards: [OnlineCard]
    let startingPlayerIndex: Int
    let clipDuration: Double
    let createdAt: Date
}

struct OnlinePlayer: Codable, Hashable {
    let gamePlayerID: String
    let displayName: String
}

struct OnlineVideoSource: Codable, Hashable {
    let sourceID: String
    let youtubeID: String
    let title: String
}

struct OnlineCard: Codable, Hashable {
    let cardID: String
    let sourceID: String
    let pairKey: String
    let position: Int
}

struct OnlineCardSelection: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let cardID: String
    let playerGamePlayerID: String
    let selectedAt: Date
}

struct OnlineTurnResolution: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let resolvingPlayerGamePlayerID: String
    let selectedCardIDs: [String]
    let matched: Bool
    let scores: [OnlinePlayerScore]
    let nextPlayerGamePlayerID: String?
    let isGameComplete: Bool
    let resolvedAt: Date
}

struct OnlinePlayerScore: Codable, Hashable {
    let gamePlayerID: String
    let score: Int
}

struct OnlineMatchEnd: Codable, Hashable, Identifiable {
    enum Reason: String, Codable, Hashable {
        case hostLeft
        case hostDisconnected
        case notEnoughPlayers
    }

    let id: String
    let matchID: String
    let hostGamePlayerID: String
    let reason: Reason
    let endedAt: Date
}

struct OnlinePlayerDisconnection: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let disconnectedGamePlayerID: String
    let nextPlayerGamePlayerID: String?
    let sentAt: Date
}

struct OnlineMatchSnapshot: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let hostGamePlayerID: String
    let cards: [OnlineCardState]
    let scores: [OnlinePlayerScore]
    let connectedPlayerIDs: [String]
    let currentPlayerGamePlayerID: String?
    let isGameComplete: Bool
    let sentAt: Date
}

struct OnlineCardState: Codable, Hashable {
    let cardID: String
    let state: State

    enum State: String, Codable, Hashable {
        case faceDown
        case selected
        case matched
    }
}

struct OnlineResyncRequest: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let requesterGamePlayerID: String
    let reason: String
    let sentAt: Date
}

enum OnlineMatchMessage: Codable, Hashable {
    case setup(OnlineMatchSetupPayload)
    case cardSelected(OnlineCardSelection)
    case turnResolved(OnlineTurnResolution)
    case matchEnded(OnlineMatchEnd)
    case playerDisconnected(OnlinePlayerDisconnection)
    case stateSnapshot(OnlineMatchSnapshot)
    case resyncRequested(OnlineResyncRequest)
}
