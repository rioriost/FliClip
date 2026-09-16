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

struct OnlineSessionStarted: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let hostGamePlayerID: String
    let playerCount: Int
    let startedAt: Date
}

struct OnlinePlaybackFinished: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let selectionID: String
    let cardID: String
    let playerGamePlayerID: String
    let finishedAt: Date
}

struct OnlineStateAcknowledgement: Codable, Hashable, Identifiable {
    let id: String
    let matchID: String
    let stateID: String
    let playerGamePlayerID: String
    let acknowledgedAt: Date
}

struct OnlineMatchEnd: Codable, Hashable, Identifiable {
    enum Reason: String, Codable, Hashable {
        case hostLeft
        case hostDisconnected
        case notEnoughPlayers
        case playbackFailed
        case synchronizationFailed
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
    case sessionStarted(OnlineSessionStarted)
    case setup(OnlineMatchSetupPayload)
    case cardSelected(OnlineCardSelection)
    case playbackFinished(OnlinePlaybackFinished)
    case stateAcknowledged(OnlineStateAcknowledgement)
    case turnResolved(OnlineTurnResolution)
    case matchEnded(OnlineMatchEnd)
    case playerDisconnected(OnlinePlayerDisconnection)
    case stateSnapshot(OnlineMatchSnapshot)
    case resyncRequested(OnlineResyncRequest)
}

enum OnlineMatchValidationError: Error, Equatable {
    case payloadTooLarge
    case invalidMessage
}

enum OnlineMatchSecurity {
    static let maxPayloadBytes = 64 * 1_024

    fileprivate static let schemaVersion = 1
    fileprivate static let maxStringLength = 160
    fileprivate static let maxReasonLength = 200
    fileprivate static let maxPlayers = 4
    fileprivate static let minPlayers = 2
    fileprivate static let maxCards = 48
    fileprivate static let minCards = 4
    fileprivate static let maxSources = 24
    fileprivate static let minSources = 2
    fileprivate static let maxScore = 24
    fileprivate static let allowedClipDurations: Set<Double> = [3, 5, 8, 10]

    static func decodeMessage(
        from data: Data,
        activeMatchID: String?,
        senderGamePlayerID: String?,
        knownHostGamePlayerID: String?
    ) throws -> OnlineMatchMessage {
        guard data.count <= maxPayloadBytes else {
            throw OnlineMatchValidationError.payloadTooLarge
        }

        let message = try JSONDecoder.fliClipOnline.decode(OnlineMatchMessage.self, from: data)
        guard message.isValid(
            activeMatchID: activeMatchID,
            senderGamePlayerID: senderGamePlayerID,
            knownHostGamePlayerID: knownHostGamePlayerID
        ) else {
            throw OnlineMatchValidationError.invalidMessage
        }
        return message
    }

    static func isValidYouTubeID(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil
    }

    fileprivate static func isSafeString(_ value: String, maxLength: Int = maxStringLength, allowEmpty: Bool = false) -> Bool {
        if !allowEmpty, value.isEmpty {
            return false
        }
        guard value.count <= maxLength else {
            return false
        }
        return !value.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
        }
    }

    fileprivate static func matchesActiveMatch(_ matchID: String, activeMatchID: String?) -> Bool {
        guard isSafeString(matchID) else {
            return false
        }
        guard let activeMatchID else {
            return true
        }
        return matchID == activeMatchID
    }

    fileprivate static func hasUniqueSafeStrings(_ values: [String]) -> Bool {
        var seen: Set<String> = []
        for value in values {
            guard isSafeString(value), seen.insert(value).inserted else {
                return false
            }
        }
        return true
    }

    fileprivate static func senderIsKnownHost(_ senderGamePlayerID: String?, knownHostGamePlayerID: String?) -> Bool {
        guard let senderGamePlayerID,
              let knownHostGamePlayerID else {
            return true
        }
        return senderGamePlayerID == knownHostGamePlayerID
    }
}

extension OnlineMatchMessage {
    func isValid(
        activeMatchID: String? = nil,
        senderGamePlayerID: String? = nil,
        knownHostGamePlayerID: String? = nil
    ) -> Bool {
        switch self {
        case let .sessionStarted(sessionStarted):
            return sessionStarted.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .setup(setup):
            return setup.isValid(senderGamePlayerID: senderGamePlayerID)
                && OnlineMatchSecurity.senderIsKnownHost(senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .cardSelected(selection):
            return selection.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID)
        case let .playbackFinished(finished):
            return finished.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID)
        case let .stateAcknowledged(acknowledgement):
            return acknowledgement.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID)
        case let .turnResolved(resolution):
            return resolution.isValid(activeMatchID: activeMatchID)
                && OnlineMatchSecurity.senderIsKnownHost(senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .matchEnded(matchEnd):
            return matchEnd.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .playerDisconnected(disconnection):
            return disconnection.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .stateSnapshot(snapshot):
            return snapshot.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID, knownHostGamePlayerID: knownHostGamePlayerID)
        case let .resyncRequested(request):
            return request.isValid(activeMatchID: activeMatchID, senderGamePlayerID: senderGamePlayerID)
        }
    }
}

extension OnlineMatchSetupPayload {
    func isValid(senderGamePlayerID: String? = nil, activeMatchID: String? = nil) -> Bool {
        validationFailureReason(senderGamePlayerID: senderGamePlayerID, activeMatchID: activeMatchID) == nil
    }

    func validationFailureReason(senderGamePlayerID: String? = nil, activeMatchID: String? = nil) -> String? {
        guard schemaVersion == OnlineMatchSecurity.schemaVersion else {
            return "schemaVersion=\(schemaVersion)"
        }
        guard OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID) else {
            return "matchID"
        }
        guard OnlineMatchSecurity.isSafeString(hostGamePlayerID) else {
            return "hostGamePlayerID"
        }
        guard senderGamePlayerID == nil || senderGamePlayerID == hostGamePlayerID else {
            return "senderGamePlayerID"
        }
        guard (OnlineMatchSecurity.minPlayers...OnlineMatchSecurity.maxPlayers).contains(players.count) else {
            return "players.count=\(players.count)"
        }
        guard (OnlineMatchSecurity.minSources...OnlineMatchSecurity.maxSources).contains(sources.count) else {
            return "sources.count=\(sources.count)"
        }
        guard (OnlineMatchSecurity.minCards...OnlineMatchSecurity.maxCards).contains(cards.count) else {
            return "cards.count=\(cards.count)"
        }
        guard cards.count.isMultiple(of: 2) else {
            return "cards.oddCount=\(cards.count)"
        }
        guard players.indices.contains(startingPlayerIndex) else {
            return "startingPlayerIndex=\(startingPlayerIndex)"
        }
        guard OnlineMatchSecurity.allowedClipDurations.contains(clipDuration) else {
            return "clipDuration=\(clipDuration)"
        }

        guard OnlineMatchSecurity.hasUniqueSafeStrings(players.map(\.gamePlayerID)),
              players.contains(where: { $0.gamePlayerID == hostGamePlayerID }),
              players.allSatisfy({ OnlineMatchSecurity.isSafeString($0.displayName, allowEmpty: true) }) else {
            return "players"
        }

        guard OnlineMatchSecurity.hasUniqueSafeStrings(sources.map(\.sourceID)),
              sources.allSatisfy({
                  OnlineMatchSecurity.isValidYouTubeID($0.youtubeID)
                      && OnlineMatchSecurity.isSafeString($0.title, allowEmpty: true)
              }) else {
            return "sources"
        }

        let sourceIDs = Set(sources.map(\.sourceID))
        guard OnlineMatchSecurity.hasUniqueSafeStrings(cards.map(\.cardID)),
              Set(cards.map(\.position)).count == cards.count,
              cards.allSatisfy({
                  (0..<cards.count).contains($0.position)
                      && sourceIDs.contains($0.sourceID)
                      && sourceIDs.contains($0.pairKey)
              }) else {
            return "cards"
        }

        let groupedByPairKey = Dictionary(grouping: cards, by: \.pairKey)
        guard groupedByPairKey.values.allSatisfy({ pairCards in
            pairCards.count == 2 && Set(pairCards.map(\.sourceID)).count == 1
        }) else {
            return "pairs"
        }
        return nil
    }
}

extension OnlineCardSelection {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(cardID)
            && OnlineMatchSecurity.isSafeString(playerGamePlayerID)
            && (senderGamePlayerID == nil || senderGamePlayerID == playerGamePlayerID)
    }
}

extension OnlineSessionStarted {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil, knownHostGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(hostGamePlayerID)
            && (OnlineMatchSecurity.minPlayers...OnlineMatchSecurity.maxPlayers).contains(playerCount)
            && (knownHostGamePlayerID == nil || knownHostGamePlayerID == hostGamePlayerID)
            && (senderGamePlayerID == nil || senderGamePlayerID == hostGamePlayerID)
    }
}

extension OnlinePlaybackFinished {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(selectionID)
            && OnlineMatchSecurity.isSafeString(cardID)
            && OnlineMatchSecurity.isSafeString(playerGamePlayerID)
            && (senderGamePlayerID == nil || senderGamePlayerID == playerGamePlayerID)
    }
}

extension OnlineStateAcknowledgement {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(stateID)
            && OnlineMatchSecurity.isSafeString(playerGamePlayerID)
            && (senderGamePlayerID == nil || senderGamePlayerID == playerGamePlayerID)
    }
}

extension OnlineTurnResolution {
    func isValid(activeMatchID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(resolvingPlayerGamePlayerID)
            && selectedCardIDs.count == 2
            && OnlineMatchSecurity.hasUniqueSafeStrings(selectedCardIDs)
            && nextPlayerGamePlayerID.map { OnlineMatchSecurity.isSafeString($0) } ?? true
            && scoresAreValid(scores)
    }
}

extension OnlineMatchEnd {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil, knownHostGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(hostGamePlayerID)
            && (knownHostGamePlayerID == nil || knownHostGamePlayerID == hostGamePlayerID)
            && (senderGamePlayerID == nil || senderGamePlayerID == hostGamePlayerID)
    }
}

extension OnlinePlayerDisconnection {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil, knownHostGamePlayerID: String? = nil) -> Bool {
        guard OnlineMatchSecurity.isSafeString(id),
              OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID),
              OnlineMatchSecurity.isSafeString(disconnectedGamePlayerID),
              nextPlayerGamePlayerID.map({ OnlineMatchSecurity.isSafeString($0) }) ?? true else {
            return false
        }

        guard let senderGamePlayerID else {
            return true
        }
        return senderGamePlayerID == disconnectedGamePlayerID || senderGamePlayerID == knownHostGamePlayerID
    }
}

extension OnlineMatchSnapshot {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil, knownHostGamePlayerID: String? = nil) -> Bool {
        guard OnlineMatchSecurity.isSafeString(id),
              OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID),
              OnlineMatchSecurity.isSafeString(hostGamePlayerID),
              (knownHostGamePlayerID == nil || knownHostGamePlayerID == hostGamePlayerID),
              (senderGamePlayerID == nil || senderGamePlayerID == hostGamePlayerID),
              cards.count <= OnlineMatchSecurity.maxCards,
              OnlineMatchSecurity.hasUniqueSafeStrings(cards.map(\.cardID)),
              scoresAreValid(scores),
              connectedPlayerIDs.count <= OnlineMatchSecurity.maxPlayers,
              OnlineMatchSecurity.hasUniqueSafeStrings(connectedPlayerIDs),
              currentPlayerGamePlayerID.map({ OnlineMatchSecurity.isSafeString($0) }) ?? true else {
            return false
        }
        return true
    }
}

extension OnlineResyncRequest {
    func isValid(activeMatchID: String? = nil, senderGamePlayerID: String? = nil) -> Bool {
        OnlineMatchSecurity.isSafeString(id)
            && OnlineMatchSecurity.matchesActiveMatch(matchID, activeMatchID: activeMatchID)
            && OnlineMatchSecurity.isSafeString(requesterGamePlayerID)
            && OnlineMatchSecurity.isSafeString(reason, maxLength: OnlineMatchSecurity.maxReasonLength, allowEmpty: true)
            && (senderGamePlayerID == nil || senderGamePlayerID == requesterGamePlayerID)
    }
}

private func scoresAreValid(_ scores: [OnlinePlayerScore]) -> Bool {
    guard scores.count <= OnlineMatchSecurity.maxPlayers,
          OnlineMatchSecurity.hasUniqueSafeStrings(scores.map(\.gamePlayerID)) else {
        return false
    }
    return scores.allSatisfy { score in
        (0...OnlineMatchSecurity.maxScore).contains(score.score)
    }
}
