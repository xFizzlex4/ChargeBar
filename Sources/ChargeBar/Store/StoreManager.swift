import Foundation
import Observation
#if MAS
import StoreKit
#endif

/// StoreKit 2 lifetime Pro unlock. Only the Mac App Store build sells anything;
/// the Direct build is fully unlocked.
@MainActor
@Observable
public final class StoreManager {
    public static let shared = StoreManager()
    public static let proProductID = "app.chargebar.mac.pro.lifetime"

    public private(set) var isProUnlocked: Bool
    public private(set) var proDisplayPrice: String?
    public private(set) var statusMessage: String?

    #if MAS
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    #endif

    private init() {
        #if MAS
        isProUnlocked = false
        #else
        isProUnlocked = true
        #endif
    }

    public func start() {
        #if MAS
        updatesTask?.cancel()
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self?.refreshEntitlements()
            }
        }
        Task {
            await loadProduct()
            await refreshEntitlements()
        }
        #endif
    }

    #if MAS
    public func refreshEntitlements() async {
        var unlocked = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement,
               transaction.productID == Self.proProductID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        isProUnlocked = unlocked
    }

    private func loadProduct() async {
        if let product = try? await Product.products(for: [Self.proProductID]).first {
            proDisplayPrice = product.displayPrice
        }
    }

    public func purchasePro() async {
        do {
            guard let product = try await Product.products(for: [Self.proProductID]).first else {
                statusMessage = "Pro is not available right now."
                return
            }
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                }
                await refreshEntitlements()
            case .userCancelled, .pending:
                break
            @unknown default:
                break
            }
        } catch {
            statusMessage = "Purchase failed: \(error.localizedDescription)"
        }
    }

    public func restorePurchases() async {
        try? await AppStore.sync()
        await refreshEntitlements()
    }
    #endif
}
