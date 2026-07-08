import Foundation
import GameKit
import UIKit

@MainActor
final class GameCenterService: NSObject, ObservableObject {
    @Published private(set) var isAuthenticated = false
    @Published private(set) var activeMatch: GKMatch?
    @Published private(set) var isHost = false
    @Published private(set) var sessionPlayerCount = 0
    @Published private(set) var expectedPlayerCount = 0
    @Published private(set) var receivedSetup: OnlineMatchSetupPayload?
    @Published private(set) var receivedCardSelection: OnlineCardSelection?
    @Published private(set) var receivedTurnResolution: OnlineTurnResolution?
    @Published private(set) var receivedMatchEnd: OnlineMatchEnd?
    @Published private(set) var receivedPlayerDisconnection: OnlinePlayerDisconnection?
    @Published private(set) var receivedMatchSnapshot: OnlineMatchSnapshot?
    @Published private(set) var receivedResyncRequest: OnlineResyncRequest?
    @Published private(set) var debugLogLines: [String] = []
    @Published var isDebugLoggingEnabled = false
    @Published var statusMessage: String?

    private var pendingHostInvite = false
    private var activeHostGamePlayerID: String?
    private var activeFliClipMatchID: String?

    var localGamePlayerID: String? {
        guard GKLocalPlayer.local.isAuthenticated else {
            return nil
        }
        return GKLocalPlayer.local.gamePlayerID
    }

    var activeMatchID: String? {
        activeFliClipMatchID
    }

    var localPlayerDiagnostics: String {
        let player = GKLocalPlayer.local
        return [
            "authenticated=\(player.isAuthenticated)",
            "player=\(player.displayName)",
            "id=\(shortGamePlayerID(player.gamePlayerID))",
            "multiplayerRestricted=\(player.isMultiplayerGamingRestricted)",
            "communicationRestricted=\(player.isPersonalizedCommunicationRestricted)",
            "underage=\(player.isUnderage)"
        ].joined(separator: ", ")
    }

    var localPlayerDebugSummary: String {
        let player = GKLocalPlayer.local
        guard player.isAuthenticated else {
            return AppText.t(ja: "未サインイン", en: "Not signed in")
        }
        return "\(player.displayName) / \(shortGamePlayerID(player.gamePlayerID))"
    }

    private func shortGamePlayerID(_ id: String) -> String {
        guard !id.isEmpty else {
            return "none"
        }
        return String(id.suffix(8))
    }

    func authenticate() {
        GKLocalPlayer.local.authenticateHandler = { [weak self] viewController, error in
            Task { @MainActor in
                guard let self else {
                    return
                }

                if let viewController {
                    self.present(viewController)
                    return
                }

                if error != nil {
                    self.isAuthenticated = false
                    self.statusMessage = AppText.t(
                        ja: "Game Centerにサインインしていません。友だち対戦を作成するときに再確認します。(\(self.localPlayerDiagnostics))",
                        en: "You are not signed in to Game Center. FliClip will check again when creating a friend match. (\(self.localPlayerDiagnostics))"
                    )
                    return
                }

                self.isAuthenticated = GKLocalPlayer.local.isAuthenticated
                if self.isAuthenticated {
                    GKLocalPlayer.local.register(self)
                    self.statusMessage = AppText.t(
                        ja: "Game Centerにサインインしました。(\(self.localPlayerDiagnostics))",
                        en: "Signed in to Game Center. (\(self.localPlayerDiagnostics))"
                    )
                }
            }
        }
    }

    var canStartSession: Bool {
        isHost && activeMatch != nil && sessionPlayerCount >= 2
    }

    func inviteFriends() {
        startMatchmaking(mode: .inviteOnly)
    }

    func findNearbyPlayers() {
        startMatchmaking(mode: .nearbyOnly)
    }

    func setDebugLoggingEnabled(_ isEnabled: Bool) {
        isDebugLoggingEnabled = isEnabled
        log(isEnabled ? "debug logging enabled" : "debug logging disabled", force: true)
    }

    func clearDebugLog() {
        debugLogLines.removeAll()
    }

    private func startMatchmaking(mode: GKMatchmakingMode) {
        guard GKLocalPlayer.local.isAuthenticated else {
            statusMessage = AppText.t(ja: "Game Centerにサインインしてください。", en: "Please sign in to Game Center.")
            log("matchmaking blocked: not authenticated")
            authenticate()
            return
        }

        guard !GKLocalPlayer.local.isMultiplayerGamingRestricted else {
            statusMessage = AppText.t(
                ja: "Game Centerがこの端末またはアカウントでマルチプレイヤーを制限しています。設定 > スクリーンタイム > コンテンツ制限 > Game Center を確認してください。(\(localPlayerDiagnostics))",
                en: "Game Center is restricting multiplayer on this device or account. Check Settings > Screen Time > Content Restrictions > Game Center. (\(localPlayerDiagnostics))"
            )
            log("matchmaking blocked: multiplayer restricted \(localPlayerDiagnostics)")
            return
        }

        guard activeMatch == nil else {
            statusMessage = AppText.t(ja: "すでに友だち対戦セッションに接続しています。", en: "Already connected to a friend match session.")
            log("matchmaking blocked: active match exists")
            return
        }

        pendingHostInvite = true

        let request = GKMatchRequest()
        request.minPlayers = 2
        request.maxPlayers = 4
        request.defaultNumberOfPlayers = 2
        request.inviteMessage = AppText.t(ja: "FliClipで推し動画神経衰弱を遊ぼう", en: "Play FliClip video memory with me")

        guard let viewController = GKMatchmakerViewController(matchRequest: request) else {
            statusMessage = AppText.t(ja: "Game Centerの招待画面を開けませんでした。", en: "Could not open the Game Center invite screen.")
            log("matchmaking failed: could not create GKMatchmakerViewController mode=\(mode.debugName)")
            return
        }
        viewController.matchmakerDelegate = self
        viewController.matchmakingMode = mode
        viewController.canStartWithMinimumPlayers = true
        statusMessage = mode == .nearbyOnly
            ? AppText.t(ja: "近くのプレイヤーを検索しています。", en: "Searching for nearby players.")
            : AppText.t(ja: "Game Centerの友だち招待を開きます。", en: "Opening Game Center friend invites.")
        log("present matchmaking mode=\(mode.debugName) \(localPlayerDiagnostics)")
        present(viewController)
    }

    func beginSession() -> [OnlinePlayer]? {
        guard let activeMatch, isHost else {
            statusMessage = AppText.t(ja: "友だち対戦セッションがありません。", en: "No friend match session is connected.")
            return nil
        }

        refreshSessionCounts(for: activeMatch)
        guard canStartSession else {
            statusMessage = AppText.t(
                ja: "友だちの参加を待っています... (connected=\(sessionPlayerCount), expected=\(expectedPlayerCount))",
                en: "Waiting for friends to join... (connected=\(sessionPlayerCount), expected=\(expectedPlayerCount))"
            )
            log("beginSession blocked: connected=\(sessionPlayerCount) expected=\(expectedPlayerCount)")
            return nil
        }

        GKMatchmaker.shared().finishMatchmaking(for: activeMatch)
        activeHostGamePlayerID = GKLocalPlayer.local.gamePlayerID
        let players = sessionPlayers(for: activeMatch)
        statusMessage = AppText.t(
            ja: "対戦セッションを開始しました。ホストがゲーム設定を行ってください。 (players=\(players.count), expected=\(expectedPlayerCount))",
            en: "Started the battle session. The host can now configure the game. (players=\(players.count), expected=\(expectedPlayerCount))"
        )
        log("beginSession players=\(players.map(\.displayName)) expected=\(expectedPlayerCount) matchID=\(activeFliClipMatchID ?? "nil")")
        return players
    }

    func sendGameSetup(sources: [VideoSource], cardCount: Int, clipDuration: Double) {
        guard let activeMatch, isHost else {
            statusMessage = AppText.t(ja: "ホストだけがゲームを開始できます。", en: "Only the host can start the game.")
            return
        }

        let youtubeSources = sources.compactMap { source -> OnlineHostSource? in
            guard case let .youtube(id, title) = source else {
                return nil
            }
            return OnlineHostSource(sourceID: source.id, youtubeID: id, title: title)
        }

        guard youtubeSources.count >= 2 else {
            statusMessage = AppText.t(ja: "オンライン対戦はYouTubeソースが2件以上必要です。", en: "Online matches require at least two YouTube sources.")
            return
        }

        guard let setup = makeSetupPayload(
            match: activeMatch,
            configuration: HostConfiguration(sources: youtubeSources, cardCount: cardCount, clipDuration: clipDuration)
        ) else {
            return
        }

        guard OnlineMatchMessage.setup(setup).isValid(
            activeMatchID: activeMatchID,
            senderGamePlayerID: setup.hostGamePlayerID,
            knownHostGamePlayerID: setup.hostGamePlayerID
        ) else {
            let reason = setup.validationFailureReason(
                senderGamePlayerID: setup.hostGamePlayerID,
                activeMatchID: activeMatchID
            ) ?? "unknown"
            statusMessage = AppText.t(
                ja: "オンライン対戦のゲーム設定が不正です。(\(reason))",
                en: "The online match setup is invalid. (\(reason))"
            )
            log("sendGameSetup invalid reason=\(reason) sources=\(setup.sources.count) cards=\(setup.cards.count) players=\(setup.players.count)")
            return
        }

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.setup(setup))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            activeHostGamePlayerID = setup.hostGamePlayerID
            receivedSetup = setup
            statusMessage = AppText.t(ja: "ゲーム設定を送信しました。", en: "Sent the game setup.")
            log("sendGameSetup matchID=\(setup.matchID) players=\(setup.players.count) sources=\(setup.sources.count) cards=\(setup.cards.count)")
        } catch {
            statusMessage = AppText.t(ja: "ゲーム設定を送信できませんでした。", en: "Could not send the game setup.")
            log("sendGameSetup failed: \(error.localizedDescription)")
        }
    }

    func setStatus(_ message: String) {
        statusMessage = message
    }

    func disconnectActiveMatch() {
        activeMatch?.disconnect()
        activeMatch = nil
        receivedSetup = nil
        receivedCardSelection = nil
        receivedTurnResolution = nil
        receivedMatchEnd = nil
        receivedPlayerDisconnection = nil
        receivedMatchSnapshot = nil
        receivedResyncRequest = nil
        pendingHostInvite = false
        isHost = false
        sessionPlayerCount = 0
        expectedPlayerCount = 0
        activeHostGamePlayerID = nil
        activeFliClipMatchID = nil
        statusMessage = AppText.t(ja: "オンライン対戦を終了しました。", en: "Online match ended.")
        log("disconnectActiveMatch")
    }

    func sendCardSelection(cardID: String, matchID: String) {
        guard let activeMatch,
              let localGamePlayerID else {
            statusMessage = AppText.t(ja: "オンライン対戦の接続がありません。", en: "No online match connection.")
            return
        }

        let selection = OnlineCardSelection(
            id: UUID().uuidString,
            matchID: matchID,
            cardID: cardID,
            playerGamePlayerID: localGamePlayerID,
            selectedAt: Date()
        )

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.cardSelected(selection))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            log("sendCardSelection cardID=\(cardID) matchID=\(matchID)")
        } catch {
            statusMessage = AppText.t(ja: "カード選択を送信できませんでした。", en: "Could not send the card selection.")
            log("sendCardSelection failed: \(error.localizedDescription)")
        }
    }

    func sendTurnResolution(_ resolution: OnlineTurnResolution) {
        guard let activeMatch else {
            statusMessage = AppText.t(ja: "オンライン対戦の接続がありません。", en: "No online match connection.")
            return
        }

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.turnResolved(resolution))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            log("sendTurnResolution matched=\(resolution.matched) complete=\(resolution.isGameComplete) next=\(resolution.nextPlayerGamePlayerID ?? "nil")")
        } catch {
            statusMessage = AppText.t(ja: "ターン結果を送信できませんでした。", en: "Could not send the turn result.")
            log("sendTurnResolution failed: \(error.localizedDescription)")
        }
    }

    func sendMatchEnd(matchID: String, hostGamePlayerID: String, reason: OnlineMatchEnd.Reason) {
        guard let activeMatch else {
            return
        }

        let matchEnd = OnlineMatchEnd(
            id: UUID().uuidString,
            matchID: matchID,
            hostGamePlayerID: hostGamePlayerID,
            reason: reason,
            endedAt: Date()
        )

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.matchEnded(matchEnd))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            log("sendMatchEnd reason=\(reason.rawValue) matchID=\(matchID)")
        } catch {
            statusMessage = AppText.t(ja: "オンライン対戦の終了通知を送信できませんでした。", en: "Could not send the online match end notice.")
            log("sendMatchEnd failed: \(error.localizedDescription)")
        }
    }

    func sendPlayerDisconnection(_ disconnection: OnlinePlayerDisconnection) {
        guard let activeMatch else {
            return
        }

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.playerDisconnected(disconnection))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            log("sendPlayerDisconnection player=\(disconnection.disconnectedGamePlayerID)")
        } catch {
            statusMessage = AppText.t(ja: "退出情報を送信できませんでした。", en: "Could not send player leave info.")
            log("sendPlayerDisconnection failed: \(error.localizedDescription)")
        }
    }

    func sendMatchSnapshot(_ snapshot: OnlineMatchSnapshot) {
        guard let activeMatch else {
            return
        }

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.stateSnapshot(snapshot))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            log("sendMatchSnapshot cards=\(snapshot.cards.count) connected=\(snapshot.connectedPlayerIDs.count)")
        } catch {
            statusMessage = AppText.t(ja: "オンライン対戦の状態同期を送信できませんでした。", en: "Could not send the online match state sync.")
            log("sendMatchSnapshot failed: \(error.localizedDescription)")
        }
    }

    func requestMatchResync(matchID: String, reason: String) {
        guard let activeMatch,
              let localGamePlayerID else {
            statusMessage = AppText.t(ja: "オンライン対戦の接続がありません。", en: "No online match connection.")
            return
        }

        let request = OnlineResyncRequest(
            id: UUID().uuidString,
            matchID: matchID,
            requesterGamePlayerID: localGamePlayerID,
            reason: reason,
            sentAt: Date()
        )

        do {
            let data = try JSONEncoder.fliClipOnline.encode(OnlineMatchMessage.resyncRequested(request))
            try activeMatch.sendData(toAllPlayers: data, with: .reliable)
            statusMessage = AppText.t(ja: "ホストへ状態同期を要求しました。", en: "Requested a state sync from the host.")
            log("requestMatchResync reason=\(reason)")
        } catch {
            statusMessage = AppText.t(ja: "状態同期の要求を送信できませんでした。", en: "Could not request a state sync.")
            log("requestMatchResync failed: \(error.localizedDescription)")
        }
    }

    private func configure(match: GKMatch, asHost: Bool) {
        activeMatch = match
        match.delegate = self
        isHost = asHost
        if asHost {
            activeHostGamePlayerID = GKLocalPlayer.local.gamePlayerID
        }
        pendingHostInvite = false
        refreshSessionCounts(for: match)
        log("configure asHost=\(asHost) players=\(sessionPlayerCount) expected=\(expectedPlayerCount) match=\(match)")
        statusMessage = asHost
            ? AppText.t(ja: "友だちの参加を待っています。揃ったら対戦開始してください。", en: "Waiting for friends to join. Start the session when everyone is ready.")
            : AppText.t(ja: "招待された対戦セッションに参加しました。ホストの開始を待っています。", en: "Joined the invited battle session. Waiting for the host to start.")
    }

    private func makeSetupPayload(match: GKMatch, configuration: HostConfiguration) -> OnlineMatchSetupPayload? {
        let matchID = activeFliClipMatchID ?? UUID().uuidString
        activeFliClipMatchID = matchID

        let pairCount = min(configuration.sources.count, max(2, configuration.cardCount / 2))
        let selectedSources = Array(configuration.sources.shuffled().prefix(pairCount))
        let sourcePayloads = selectedSources.map { source in
            OnlineVideoSource(sourceID: source.sourceID, youtubeID: source.youtubeID, title: source.title)
        }

        let shuffledCards = selectedSources.flatMap { source in
            [
                OnlineCard(cardID: UUID().uuidString, sourceID: source.sourceID, pairKey: source.sourceID, position: 0),
                OnlineCard(cardID: UUID().uuidString, sourceID: source.sourceID, pairKey: source.sourceID, position: 0)
            ]
        }.shuffled()

        let cards = shuffledCards.enumerated().map { index, card in
            OnlineCard(cardID: card.cardID, sourceID: card.sourceID, pairKey: card.pairKey, position: index)
        }

        let players = sessionPlayers(for: match)

        return OnlineMatchSetupPayload(
            schemaVersion: 1,
            matchID: matchID,
            hostGamePlayerID: GKLocalPlayer.local.gamePlayerID,
            players: players,
            sources: sourcePayloads,
            cards: cards,
            startingPlayerIndex: 0,
            clipDuration: configuration.clipDuration,
            createdAt: Date()
        )
    }

    private func sessionPlayers(for match: GKMatch) -> [OnlinePlayer] {
        ([GKLocalPlayer.local] + match.players).map { player in
            OnlinePlayer(gamePlayerID: player.gamePlayerID, displayName: player.displayName)
        }
    }

    private func refreshSessionCounts(for match: GKMatch) {
        sessionPlayerCount = match.players.count + 1
        expectedPlayerCount = match.expectedPlayerCount
        log("counts players=\(sessionPlayerCount) expected=\(expectedPlayerCount) remotePlayers=\(match.players.map(\.displayName))")
    }

    private func handle(messageData data: Data, fromRemotePlayer player: GKPlayer) {
        do {
            let message = try OnlineMatchSecurity.decodeMessage(
                from: data,
                activeMatchID: activeMatchID,
                senderGamePlayerID: player.gamePlayerID,
                knownHostGamePlayerID: activeHostGamePlayerID
            )
            switch message {
            case let .setup(setup):
                activeHostGamePlayerID = setup.hostGamePlayerID
                activeFliClipMatchID = setup.matchID
                receivedSetup = setup
                statusMessage = AppText.t(ja: "オンライン対戦の初期設定を受信しました。", en: "Received online match setup.")
                log("receive setup matchID=\(setup.matchID) players=\(setup.players.count) cards=\(setup.cards.count)")
            case let .cardSelected(selection):
                receivedCardSelection = selection
                log("receive cardSelected player=\(selection.playerGamePlayerID) card=\(selection.cardID)")
            case let .turnResolved(resolution):
                receivedTurnResolution = resolution
                log("receive turnResolved matched=\(resolution.matched) complete=\(resolution.isGameComplete)")
            case let .matchEnded(matchEnd):
                receivedMatchEnd = matchEnd
                log("receive matchEnded reason=\(matchEnd.reason.rawValue)")
                switch matchEnd.reason {
                case .hostLeft, .hostDisconnected:
                    statusMessage = AppText.t(ja: "ホストが退出したため、オンライン対戦を終了しました。", en: "The host left, so the online match ended.")
                case .notEnoughPlayers:
                    statusMessage = AppText.t(ja: "参加者が1人になったため、オンライン対戦を終了しました。", en: "Only one player remained, so the online match ended.")
                }
            case let .playerDisconnected(disconnection):
                receivedPlayerDisconnection = disconnection
                statusMessage = AppText.t(ja: "参加者が退出しました。", en: "A player left.")
                log("receive playerDisconnected player=\(disconnection.disconnectedGamePlayerID)")
            case let .stateSnapshot(snapshot):
                receivedMatchSnapshot = snapshot
                statusMessage = AppText.t(ja: "オンライン対戦の状態を同期しました。", en: "Synced the online match state.")
                log("receive stateSnapshot cards=\(snapshot.cards.count) connected=\(snapshot.connectedPlayerIDs.count)")
            case let .resyncRequested(request):
                receivedResyncRequest = request
                log("receive resyncRequested reason=\(request.reason)")
            }
        } catch OnlineMatchValidationError.payloadTooLarge {
            statusMessage = AppText.t(ja: "オンライン対戦データが大きすぎるため破棄しました。", en: "Discarded oversized online match data.")
            log("receive invalid: payloadTooLarge bytes=\(data.count)")
        } catch OnlineMatchValidationError.invalidMessage {
            statusMessage = AppText.t(ja: "不正なオンライン対戦データを破棄しました。", en: "Discarded invalid online match data.")
            log("receive invalid: invalidMessage bytes=\(data.count) from=\(player.displayName)")
        } catch {
            statusMessage = AppText.t(ja: "オンライン対戦データを読み込めませんでした。", en: "Could not read online match data.")
            log("receive invalid: decode error \(error.localizedDescription)")
        }
    }

    private func present(_ viewController: UIViewController) {
        guard let presenter = UIApplication.shared.fliClipTopViewController else {
            statusMessage = AppText.t(ja: "画面表示の準備ができていません。", en: "The screen is not ready yet.")
            return
        }
        presenter.present(viewController, animated: true)
    }
}

extension GameCenterService: @preconcurrency GKMatchmakerViewControllerDelegate {
    func matchmakerViewControllerWasCancelled(_ viewController: GKMatchmakerViewController) {
        viewController.dismiss(animated: true)
        pendingHostInvite = false
        statusMessage = AppText.t(ja: "オンライン対戦の作成をキャンセルしました。", en: "Cancelled online match creation.")
        log("matchmaker cancelled")
    }

    func matchmakerViewController(_ viewController: GKMatchmakerViewController, didFailWithError error: Error) {
        viewController.dismiss(animated: true)
        pendingHostInvite = false
        let nsError = error as NSError
        statusMessage = AppText.t(
            ja: "オンライン対戦の作成に失敗しました: \(error.localizedDescription) [\(nsError.domain) \(nsError.code)] (\(localPlayerDiagnostics))",
            en: "Failed to create online match: \(error.localizedDescription) [\(nsError.domain) \(nsError.code)] (\(localPlayerDiagnostics))"
        )
        log("matchmaker failed domain=\(nsError.domain) code=\(nsError.code) message=\(error.localizedDescription)")
    }

    func matchmakerViewController(_ viewController: GKMatchmakerViewController, didFind match: GKMatch) {
        viewController.dismiss(animated: true)
        log("didFindMatch pendingHostInvite=\(pendingHostInvite) players=\(match.players.count + 1) expected=\(match.expectedPlayerCount) match=\(match)")
        configure(match: match, asHost: pendingHostInvite)
    }
}

extension GameCenterService: @preconcurrency GKMatchDelegate {
    func match(_ match: GKMatch, didReceive data: Data, fromRemotePlayer player: GKPlayer) {
        handle(messageData: data, fromRemotePlayer: player)
    }

    func match(_ match: GKMatch, player: GKPlayer, didChange state: GKPlayerConnectionState) {
        refreshSessionCounts(for: match)
        log("didChange player=\(player.displayName) state=\(state.rawValue) players=\(sessionPlayerCount) expected=\(expectedPlayerCount)")

        switch state {
        case .connected:
            statusMessage = AppText.t(ja: "\(player.displayName) が参加しました。", en: "\(player.displayName) joined.")
        case .disconnected:
            statusMessage = AppText.t(ja: "\(player.displayName) が退出しました。", en: "\(player.displayName) left.")
            let currentMatchID = activeFliClipMatchID ?? match.description
            if player.gamePlayerID == activeHostGamePlayerID {
                receivedMatchEnd = OnlineMatchEnd(
                    id: UUID().uuidString,
                    matchID: currentMatchID,
                    hostGamePlayerID: player.gamePlayerID,
                    reason: .hostDisconnected,
                    endedAt: Date()
                )
                activeMatch = nil
                isHost = false
                sessionPlayerCount = 0
                expectedPlayerCount = 0
                statusMessage = AppText.t(ja: "ホストが退出したため、オンライン対戦を終了しました。", en: "The host left, so the online match ended.")
            } else {
                receivedPlayerDisconnection = OnlinePlayerDisconnection(
                    id: UUID().uuidString,
                    matchID: currentMatchID,
                    disconnectedGamePlayerID: player.gamePlayerID,
                    nextPlayerGamePlayerID: nil,
                    sentAt: Date()
                )
            }
        case .unknown:
            break
        @unknown default:
            break
        }

        refreshSessionCounts(for: match)
    }
}

extension GameCenterService: @preconcurrency GKLocalPlayerListener {
    func player(_ player: GKPlayer, didAccept invite: GKInvite) {
        guard let viewController = GKMatchmakerViewController(invite: invite) else {
            statusMessage = AppText.t(ja: "Game Centerの招待を開けませんでした。", en: "Could not open the Game Center invite.")
            return
        }
        pendingHostInvite = false
        activeHostGamePlayerID = invite.sender.gamePlayerID
        viewController.matchmakerDelegate = self
        viewController.canStartWithMinimumPlayers = true
        log("didAccept invite sender=\(invite.sender.displayName)")
        present(viewController)
    }
}

private extension GameCenterService {
    func log(_ message: String, force: Bool = false) {
        guard isDebugLoggingEnabled || force else {
            return
        }
        let line = "\(Self.logTimestampFormatter.string(from: Date())) \(message)"
        print("[FliClipGameCenter] \(line)")
        debugLogLines.append(line)
        if debugLogLines.count > 80 {
            debugLogLines.removeFirst(debugLogLines.count - 80)
        }
    }

    static let logTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

private extension GKMatchmakingMode {
    var debugName: String {
        switch self {
        case .default:
            return "default"
        case .nearbyOnly:
            return "nearbyOnly"
        case .automatchOnly:
            return "automatchOnly"
        case .inviteOnly:
            return "inviteOnly"
        @unknown default:
            return "unknown(\(rawValue))"
        }
    }
}

private struct HostConfiguration {
    let sources: [OnlineHostSource]
    let cardCount: Int
    let clipDuration: Double
}

private struct OnlineHostSource {
    let sourceID: String
    let youtubeID: String
    let title: String
}

private extension UIApplication {
    var fliClipTopViewController: UIViewController? {
        connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }?
            .rootViewController?
            .fliClipTopPresentedViewController
    }
}

private extension UIViewController {
    var fliClipTopPresentedViewController: UIViewController {
        if let presentedViewController {
            return presentedViewController.fliClipTopPresentedViewController
        }
        if let navigationController = self as? UINavigationController,
           let visibleViewController = navigationController.visibleViewController {
            return visibleViewController.fliClipTopPresentedViewController
        }
        if let tabBarController = self as? UITabBarController,
           let selectedViewController = tabBarController.selectedViewController {
            return selectedViewController.fliClipTopPresentedViewController
        }
        return self
    }
}
