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
    private let currentEntitlements: () async -> [BattlePassEntitlement]
    private var entitlementRefreshGeneration = 0
    private var revokedTransactionIDs: Set<UInt64> = []

    init(
        currentEntitlements: (() async -> [BattlePassEntitlement])? = nil,
        startAutomatically: Bool = true
    ) {
        self.currentEntitlements = currentEntitlements ?? Self.storeKitEntitlements
        if startAutomatically {
            updatesTask = listenForTransactions()
            Task { [weak self] in
                await self?.refreshPurchasedProducts()
                await self?.loadProducts()
            }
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
                await handleVerifiedTransaction(BattlePassEntitlement(transaction))
                statusMessage = isEveryoneBattlePassUnlocked
                    ? AppText.t(ja: "みんなで対戦パスを購入しました。", en: "Everyone Battle Pass purchased.")
                    : AppText.t(ja: "有効な購入を確認できませんでした。購入を復元してください。", en: "Could not confirm an active purchase. Please restore purchases.")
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
        entitlementRefreshGeneration += 1
        let generation = entitlementRefreshGeneration
        let entitlements = await currentEntitlements()
        guard generation == entitlementRefreshGeneration else {
            return
        }
        isEveryoneBattlePassUnlocked = entitlements.contains {
            $0.productID == Self.everyoneBattlePassProductID
                && $0.isActive
                && !revokedTransactionIDs.contains($0.transactionID)
        }
    }

    func handleVerifiedTransaction(_ entitlement: BattlePassEntitlement) async {
        guard entitlement.productID == Self.everyoneBattlePassProductID else {
            return
        }
        if entitlement.revocationDate != nil {
            revokedTransactionIDs.insert(entitlement.transactionID)
            isEveryoneBattlePassUnlocked = false
        } else {
            revokedTransactionIDs.remove(entitlement.transactionID)
        }
        await refreshPurchasedProducts()
        if isRestoringPurchases, isEveryoneBattlePassUnlocked {
            statusMessage = AppText.t(ja: "購入を復元しました。", en: "Purchase restored.")
        }
    }

    private func waitForBattlePassEntitlement() async -> Bool {
        for _ in 0..<6 {
            await refreshPurchasedProducts()
            if isEveryoneBattlePassUnlocked {
                return true
            }
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return false
            }
        }
        return false
    }

    private static func storeKitEntitlements() async -> [BattlePassEntitlement] {
        var entitlements: [BattlePassEntitlement] = []
        for await result in Transaction.currentEntitlements {
            guard case let .verified(transaction) = result else {
                continue
            }
            entitlements.append(BattlePassEntitlement(transaction))
        }
        return entitlements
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
                await self.handleVerifiedTransaction(BattlePassEntitlement(transaction))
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

struct BattlePassEntitlement {
    let transactionID: UInt64
    let productID: String
    let revocationDate: Date?
    let expirationDate: Date?
    let isUpgraded: Bool

    init(
        transactionID: UInt64,
        productID: String,
        revocationDate: Date? = nil,
        expirationDate: Date? = nil,
        isUpgraded: Bool = false
    ) {
        self.transactionID = transactionID
        self.productID = productID
        self.revocationDate = revocationDate
        self.expirationDate = expirationDate
        self.isUpgraded = isUpgraded
    }

    fileprivate init(_ transaction: Transaction) {
        self.init(
            transactionID: transaction.id,
            productID: transaction.productID,
            revocationDate: transaction.revocationDate,
            expirationDate: transaction.expirationDate,
            isUpgraded: transaction.isUpgraded
        )
    }

    var isActive: Bool {
        revocationDate == nil && !isUpgraded && (expirationDate.map { $0 > Date() } ?? true)
    }
}
