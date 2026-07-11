import StoreKit
import SwiftUI

struct OnlineBattlePanel: View {
    @ObservedObject var purchaseManager: PurchaseManager
    @ObservedObject var gameCenter: GameCenterService

    var isSessionActive: Bool
    var canStartOnlineGame: Bool
    var onInviteFriends: () -> Void
    var onBeginSession: () -> Void
    var onStartOnlineGame: () -> Void
    var onEndSession: () -> Void
    var onShowPaywall: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppText.t(ja: "みんなで対戦", en: "Battle Together"))
                .font(.headline)
                .foregroundStyle(FliClipTheme.ink)

            if let message = gameCenter.statusMessage ?? purchaseManager.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.66))
            }

            Button(action: onShowPaywall) {
                Text(purchaseManager.isEveryoneBattlePassUnlocked ? AppText.t(ja: "購入済み", en: "Purchased") : AppText.t(ja: "パスを購入", en: "Buy Pass"))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            }
            .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.softLilac))
            .disabled(purchaseManager.isLoading || purchaseManager.isEveryoneBattlePassUnlocked)

            matchmakingControls

            if gameCenter.isDebugModeAvailable && gameCenter.activeMatch == nil && !isSessionActive {
                Text(AppText.t(ja: "この端末: \(gameCenter.localPlayerDebugSummary)", en: "This device: \(gameCenter.localPlayerDebugSummary)"))
                    .font(.caption2.monospaced())
                    .foregroundStyle(FliClipTheme.ink.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let guidanceText {
                Text(guidanceText)
                    .font(.caption2)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.54))
            }

            if gameCenter.isDebugModeAvailable {
                debugControls
            }
        }
        .padding(14)
        .background(FliClipTheme.cardSurface.opacity(0.70), in: RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder
    private var matchmakingControls: some View {
        if isSessionActive, gameCenter.isHost {
            HStack(spacing: 8) {
                Button(action: onStartOnlineGame) {
                    Label(AppText.t(ja: "対戦開始", en: "Start Game"), systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.74)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                }
                .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
                .disabled(isStartOnlineGameDisabled)

                Button(action: onEndSession) {
                    Label(AppText.t(ja: "対戦終了", en: "End Session"), systemImage: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.74)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                }
                .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.softLilac))
                .disabled(purchaseManager.isLoading)
            }
        } else if isSessionActive || gameCenter.activeMatch != nil {
            Button(action: sessionAction) {
                Label(sessionTitle, systemImage: sessionIcon)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            }
            .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
            .disabled(isSessionButtonDisabled)
        } else {
            Button(action: onInviteFriends) {
                Label(AppText.t(ja: "友だちを招待", en: "Invite Friends"), systemImage: "person.badge.plus")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            }
            .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
            .disabled(isMatchmakingDisabled)
        }
    }

    private var sessionTitle: String {
        if isSessionActive {
            return gameCenter.isHost ? AppText.t(ja: "対戦終了", en: "End Session") : AppText.t(ja: "参加中", en: "Joined")
        }
        if gameCenter.activeMatch != nil {
            return gameCenter.isHost ? AppText.t(ja: "対戦開始", en: "Start Session") : AppText.t(ja: "待機中", en: "Waiting")
        }
        return AppText.t(ja: "友だちを招待", en: "Invite Friends")
    }

    private var sessionIcon: String {
        if isSessionActive {
            return gameCenter.isHost ? "xmark.circle.fill" : "person.2.fill"
        }
        if gameCenter.activeMatch != nil {
            return gameCenter.isHost ? "play.fill" : "hourglass"
        }
        return "person.badge.plus"
    }

    private var isMatchmakingDisabled: Bool {
        purchaseManager.isLoading || !purchaseManager.isEveryoneBattlePassUnlocked
    }

    private var isSessionButtonDisabled: Bool {
        if purchaseManager.isLoading || !purchaseManager.isEveryoneBattlePassUnlocked {
            return true
        }
        if isSessionActive {
            return !gameCenter.isHost
        }
        if gameCenter.activeMatch != nil {
            return !gameCenter.canStartSession || !canStartOnlineGame
        }
        return false
    }

    private var isStartOnlineGameDisabled: Bool {
        purchaseManager.isLoading || !purchaseManager.isEveryoneBattlePassUnlocked || !canStartOnlineGame
    }

    private func sessionAction() {
        if isSessionActive {
            onEndSession()
        } else if gameCenter.activeMatch != nil {
            onBeginSession()
        }
    }

    private var guidanceText: String? {
        if !purchaseManager.isEveryoneBattlePassUnlocked {
            return AppText.t(ja: "ホストがパスを購入すると友だちを招待できます。", en: "The host can invite friends after buying the pass.")
        }
        if isSessionActive {
            return gameCenter.isHost
                ? AppText.t(ja: "動画ソースを設定して対戦開始できます。終了する場合は対戦終了を押してください。", en: "Set video sources and start the next game. Use End Session when finished.")
                : AppText.t(ja: "ホストが次のゲームを開始するまで待っています。", en: "Waiting for the host to start the next game.")
        }
        if gameCenter.activeMatch != nil {
            return gameCenter.isHost
                ? AppText.t(ja: "動画ソースを設定して、友だちが揃ったら対戦開始してください。", en: "Set video sources, then start when everyone has joined.")
                : AppText.t(ja: "ホストが対戦開始するまで待っています。", en: "Waiting for the host to start the session.")
        }
        return AppText.t(ja: "Game Centerの招待画面から友だちや近くのプレイヤーを選べます。", en: "Use the Game Center invite screen to pick friends or nearby players.")
    }

    private var debugControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { gameCenter.isDebugLoggingEnabled },
                set: { gameCenter.setDebugLoggingEnabled($0) }
            )) {
                Text(AppText.t(ja: "デバッグログ", en: "Debug Logs"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FliClipTheme.ink.opacity(0.72))
            }
            .toggleStyle(.switch)

            if gameCenter.isDebugLoggingEnabled {
                HStack {
                    Text(AppText.t(ja: "Game Centerログ", en: "Game Center Logs"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(FliClipTheme.ink.opacity(0.58))

                    Spacer()

                    Button(AppText.t(ja: "消去", en: "Clear")) {
                        gameCenter.clearDebugLog()
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(FliClipTheme.brandPink)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(gameCenter.debugLogLines.suffix(12).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .foregroundStyle(FliClipTheme.ink.opacity(0.62))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 132)
                .padding(8)
                .background(FliClipTheme.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

struct OnlinePassSheet: View {
    @ObservedObject var purchaseManager: PurchaseManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Image(systemName: "person.2.wave.2.fill")
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(FliClipTheme.softLilac)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(FliClipTheme.ink.opacity(0.42))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppText.t(ja: "閉じる", en: "Close"))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(AppText.t(ja: "みんなで対戦パス", en: "Everyone Battle Pass"))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(FliClipTheme.ink)

                Text(AppText.t(
                    ja: "好きなVTuberや推しのショート動画で、友だちとオンライン対戦。パスを持っている人が1人いれば、招待された友だちは購入不要です。",
                    en: "Play online with friends using your favorite VTuber or creator Shorts. Only the host needs the pass; invited friends do not need to buy it."
                ))
                    .font(.body)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                PassFeatureRow(text: AppText.t(ja: "友だちをGame Centerで招待", en: "Invite friends with Game Center"))
                PassFeatureRow(text: AppText.t(ja: "ホストの動画リストとカード配置を共有", en: "Share the host's video list and card layout"))
                PassFeatureRow(text: AppText.t(ja: "動画ファイルはダウンロードせず公式プレイヤーで再生", en: "Play through the official player without downloading videos"))
            }

            if let message = purchaseManager.statusMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(FliClipTheme.ink.opacity(0.62))
            }

            Spacer()

            Button {
                Task {
                    await purchaseManager.purchaseEveryoneBattlePass()
                    if purchaseManager.isEveryoneBattlePassUnlocked {
                        dismiss()
                    }
                }
            } label: {
                if purchaseManager.isLoading {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                } else {
                    Text(purchaseButtonTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                }
            }
            .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.brandPink))
            .disabled(purchaseManager.isLoading || purchaseManager.isEveryoneBattlePassUnlocked)

            Button {
                Task {
                    await purchaseManager.restorePurchases()
                }
            } label: {
                Text(AppText.t(ja: "購入を復元", en: "Restore Purchases"))
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
            }
            .buttonStyle(FliClipFilledButtonStyle(color: FliClipTheme.mintPop))
            .disabled(purchaseManager.isLoading)
        }
        .padding(22)
        .background(FliClipTheme.homeBackground.ignoresSafeArea())
        .task {
            await purchaseManager.loadProducts()
        }
    }

    private var purchaseButtonTitle: String {
        if purchaseManager.isEveryoneBattlePassUnlocked {
            return AppText.t(ja: "購入済み", en: "Purchased")
        }
        if let product = purchaseManager.everyoneBattlePassProduct {
            return AppText.t(ja: "\(product.displayPrice)で購入", en: "Buy for \(product.displayPrice)")
        }
        return AppText.t(ja: "¥480で購入", en: "Buy for ¥480")
    }
}

private struct PassFeatureRow: View {
    var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(FliClipTheme.mintPop)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(FliClipTheme.ink.opacity(0.72))
        }
    }
}
