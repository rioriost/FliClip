import XCTest
@testable import FliClip

@MainActor
final class PurchaseManagerTests: XCTestCase {
    func testVerifiedPurchaseAndRevocationUpdateTheActualManager() async {
        let active = entitlement(id: 1)
        var current = [active]
        let manager = PurchaseManager(currentEntitlements: { current }, startAutomatically: false)

        await manager.handleVerifiedTransaction(active)
        XCTAssertTrue(manager.isEveryoneBattlePassUnlocked)

        let revoked = entitlement(id: 1, revokedAt: Date())
        current = [revoked]
        await manager.handleVerifiedTransaction(revoked)
        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)
    }

    func testRevocationOverridesAStaleCurrentEntitlementAndDoesNotBlockRepurchase() async {
        let original = entitlement(id: 1)
        var current = [original]
        let manager = PurchaseManager(currentEntitlements: { current }, startAutomatically: false)
        await manager.refreshPurchasedProducts()
        XCTAssertTrue(manager.isEveryoneBattlePassUnlocked)

        await manager.handleVerifiedTransaction(entitlement(id: 1, revokedAt: Date()))
        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)
        await manager.refreshPurchasedProducts()
        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)

        let repurchased = entitlement(id: 2)
        current = [repurchased]
        await manager.handleVerifiedTransaction(repurchased)
        XCTAssertTrue(manager.isEveryoneBattlePassUnlocked)
    }

    func testCurrentEntitlementRefreshRejectsInvalidAndUnrelatedPurchases() async {
        let current = [
            entitlement(id: 1, revokedAt: Date()),
            entitlement(id: 2, expiresAt: Date(timeIntervalSince1970: 0)),
            BattlePassEntitlement(
                transactionID: 3, productID: PurchaseManager.everyoneBattlePassProductID, isUpgraded: true
            ),
            BattlePassEntitlement(transactionID: 4, productID: "unrelated.product")
        ]
        let manager = PurchaseManager(currentEntitlements: { current }, startAutomatically: false)

        await manager.refreshPurchasedProducts()

        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)
    }

    func testNewVerifiedActiveUpdateCanRestoreTheSameTransaction() async {
        let active = entitlement(id: 1)
        let manager = PurchaseManager(currentEntitlements: { [active] }, startAutomatically: false)
        await manager.handleVerifiedTransaction(entitlement(id: 1, revokedAt: Date()))
        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)

        await manager.handleVerifiedTransaction(active)

        XCTAssertTrue(manager.isEveryoneBattlePassUnlocked)
    }

    func testUnrelatedUpdateDoesNotUnlockThePass() async {
        var readCount = 0
        let manager = PurchaseManager(currentEntitlements: {
            readCount += 1
            return []
        }, startAutomatically: false)

        await manager.handleVerifiedTransaction(
            BattlePassEntitlement(transactionID: 1, productID: "unrelated.product")
        )

        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)
        XCTAssertEqual(readCount, 0)
    }

    func testOlderRefreshCannotOverwriteANewerRevocation() async {
        let active = entitlement(id: 1)
        var readCount = 0
        var firstRead: CheckedContinuation<[BattlePassEntitlement], Never>?
        let readStarted = expectation(description: "First entitlement read started")
        let manager = PurchaseManager(currentEntitlements: {
            readCount += 1
            if readCount == 1 {
                return await withCheckedContinuation { continuation in
                    firstRead = continuation
                    readStarted.fulfill()
                }
            }
            return []
        }, startAutomatically: false)

        let oldRefresh = Task { await manager.refreshPurchasedProducts() }
        await fulfillment(of: [readStarted], timeout: 1)
        await manager.handleVerifiedTransaction(entitlement(id: 1, revokedAt: Date()))
        firstRead?.resume(returning: [active])
        await oldRefresh.value

        XCTAssertFalse(manager.isEveryoneBattlePassUnlocked)
        XCTAssertEqual(readCount, 2)
    }

    func testMissingProductPriceNeverUsesAFixedFallback() {
        let title = OnlinePassSheet.purchaseTitle(isUnlocked: false, displayPrice: nil)
        XCTAssertEqual(title, AppText.t(ja: "商品情報を再取得", en: "Retry product info"))
        XCTAssertFalse(title.contains("480"))
        XCTAssertFalse(title.contains("¥"))
    }

    func testPurchaseTitleUsesStorefrontPriceVerbatim() {
        for price in ["$4.99", "€4,99", "¥800"] {
            XCTAssertTrue(OnlinePassSheet.purchaseTitle(isUnlocked: false, displayPrice: price).contains(price))
        }
        XCTAssertEqual(
            OnlinePassSheet.purchaseTitle(isUnlocked: true, displayPrice: nil),
            AppText.t(ja: "購入済み", en: "Purchased")
        )
    }

    private func entitlement(
        id: UInt64,
        revokedAt: Date? = nil,
        expiresAt: Date? = nil
    ) -> BattlePassEntitlement {
        BattlePassEntitlement(
            transactionID: id,
            productID: PurchaseManager.everyoneBattlePassProductID,
            revocationDate: revokedAt,
            expirationDate: expiresAt
        )
    }
}
