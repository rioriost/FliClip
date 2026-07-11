import Foundation
import StoreKit

@MainActor
final class PurchaseManager: ObservableObject {
    static let everyoneBattlePassProductID = "st.rio.fliclip.pass"

    @Published private(set) var everyoneBattlePassProduct: Product?
    @Published private(set) var isEveryoneBattlePassUnlocked = false
    @Published private(set) var isLoading = false
    @Published var statusMessage: String?

    private var updatesTask: Task<Void, Never>?
    private var isRestoringPurchases = false

    init() {
        updatesTask = listenForTransactions()
        Task {
            await refreshPurchasedProducts()
            await loadProducts()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    func loadProducts() async {
        isLoading = true
        defer { isLoading = false }

        do {
            let products = try await Product.products(for: [Self.everyoneBattlePassProductID])
            everyoneBattlePassProduct = products.first
            if products.isEmpty {
                statusMessage = AppText.t(ja: "みんなで対戦パスの商品情報を取得できません。App Store Connectの設定を確認してください。", en: "Could not load Everyone Battle Pass product info. Check App Store Connect settings.")
            }
        } catch {
            statusMessage = AppText.t(ja: "商品情報の取得に失敗しました。", en: "Failed to load product info.")
        }
    }

    func purchaseEveryoneBattlePass() async {
        if everyoneBattlePassProduct == nil {
            await loadProducts()
        }
        guard let product = everyoneBattlePassProduct else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let result = try await product.purchase()
            switch result {
            case let .success(verification):
                let transaction = try checkVerified(verification)
                isEveryoneBattlePassUnlocked = true
                statusMessage = AppText.t(ja: "みんなで対戦パスを購入しました。", en: "Everyone Battle Pass purchased.")
                await transaction.finish()
            case .pending:
                statusMessage = AppText.t(ja: "購入は承認待ちです。", en: "Purchase is pending approval.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            statusMessage = AppText.t(ja: "購入を完了できませんでした。", en: "Could not complete the purchase.")
        }
    }

    func restorePurchases() async {
        guard !isRestoringPurchases else {
            return
        }

        isLoading = true
        isRestoringPurchases = true
        statusMessage = AppText.t(ja: "購入を復元しています...", en: "Restoring purchases...")
        defer {
            isLoading = false
            isRestoringPurchases = false
        }

        var syncError: Error?
        do {
            try await AppStore.sync()
        } catch {
            syncError = error
        }

        if await waitForBattlePassEntitlement() {
            statusMessage = AppText.t(ja: "購入を復元しました。", en: "Purchase restored.")
        } else if syncError != nil {
            statusMessage = AppText.t(ja: "購入の復元に失敗しました。", en: "Failed to restore purchases.")
        } else {
            statusMessage = AppText.t(ja: "復元できる購入はありませんでした。", en: "No purchases to restore.")
        }
    }

    func refreshPurchasedProducts() async {
        isEveryoneBattlePassUnlocked = await hasBattlePassEntitlement()
    }

    private func waitForBattlePassEntitlement() async -> Bool {
        for _ in 0..<6 {
            if await hasBattlePassEntitlement() {
                isEveryoneBattlePassUnlocked = true
                return true
            }
            try? await Task.sleep(for: .milliseconds(350))
        }
        isEveryoneBattlePassUnlocked = false
        return false
    }

    private func hasBattlePassEntitlement() async -> Bool {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            guard let transaction = try? checkVerified(result) else {
                continue
            }
            if transaction.productID == Self.everyoneBattlePassProductID {
                unlocked = true
            }
        }
        return unlocked
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task { [weak self] in
            for await result in Transaction.updates {
                guard let self else {
                    return
                }
                guard let transaction = try? self.checkVerified(result) else {
                    continue
                }
                if transaction.productID == Self.everyoneBattlePassProductID {
                    await MainActor.run {
                        self.isEveryoneBattlePassUnlocked = true
                        if self.isRestoringPurchases {
                            self.statusMessage = AppText.t(ja: "購入を復元しました。", en: "Purchase restored.")
                        }
                    }
                }
                await transaction.finish()
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case let .verified(safe):
            return safe
        case .unverified:
            throw StoreKitError.notAvailableInStorefront
        }
    }
}
