import StoreKit
import SwiftUI

/// Pro as a one-time purchase, through StoreKit 2. Only the App Store build starts free (the APPSTORE flag): a
/// build from source has everything and never asks for money.
@MainActor @Observable
final class Purchases {
    static let productID = "org.leogaudin.openrestore.pro"

    static var startsFree: Bool {
        #if APPSTORE
        true
        #elseif DEBUG
        UserDefaults.standard.bool(forKey: "debugFree")
        #else
        false
        #endif
    }

    private(set) var product: Product?
    private(set) var isLoadingProduct = false
    /// What the purchase screen is in the middle of. Apple can take half a minute to show its payment window.
    enum Step { case offering, buying, restoring, unlocked }
    private(set) var step = Step.offering
    private(set) var message: String?
    /// Whether the purchase screen is up.
    var isOffering = false {
        didSet { if isOffering && !oldValue && step == .unlocked { step = .offering } }
    }
    /// Told whether Pro is owned, whenever that is known or changes.
    @ObservationIgnored private var onChange: (Bool) -> Void = { _ in }
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Loads the product, learns what is already owned, and listens for purchases made on another Mac.
    func start(onChange: @escaping (Bool) -> Void) async {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "debugPurchase") != nil { return }
        #endif
        guard Self.startsFree, updates == nil else { return }
        self.onChange = onChange
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                guard let self, case .verified(let transaction) = result else { continue }
                await transaction.finish()
                await self.refresh()
            }
        }
        await refresh()
        await loadProduct()
    }

    /// Asks the store for the product. Without an answer it stays nil, for the screen to say so and try again.
    func loadProduct() async {
        guard product == nil, !isLoadingProduct else { return }
        isLoadingProduct = true
        defer { isLoadingProduct = false }
        product = try? await Product.products(for: [Self.productID]).first
    }

    private func refresh() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                owned = true
            }
        }
        if owned { unlock() } else { onChange(false) }
    }

    private func unlock() {
        onChange(true)
        step = .unlocked
    }

    /// `purchase` is the window's own action, so Apple's payment window opens over it.
    func buy(with purchase: PurchaseAction) async {
        guard let product else { return }
        await attempt(.buying) {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                self.unlock()
                await transaction.finish()
            case .success(.unverified):
                self.message = String(localized: "The purchase could not be verified.")
            case .pending:
                self.message = String(localized: "The purchase is waiting for approval. Pro unlocks by itself once it's approved.")
            case .userCancelled: break
            @unknown default: break
            }
        }
    }

    func restore() async {
        await attempt(.restoring) {
            try await AppStore.sync()
            await self.refresh()
            if self.step != .unlocked { self.message = String(localized: "No earlier purchase was found for this Apple Account.") }
        }
    }

    private func attempt(_ step: Step, _ work: () async throws -> Void) async {
        guard self.step == .offering else { return }
        self.step = step
        message = nil
        do { try await work() } catch StoreKitError.userCancelled {} catch { message = error.localizedDescription }
        if self.step == step { self.step = .offering }
    }

    #if DEBUG
    /// Shows a step of the purchase without buying anything.
    func debugShow(_ name: String) {
        isOffering = true
        step = name == "unlocked" ? .unlocked : name == "buying" ? .buying : .offering
    }
    #endif
}

/// What Pro adds, what it costs, and the button to buy it.
struct ProSheet: View {
    let purchases: Purchases
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase

    var body: some View {
        Group {
            if purchases.step == .unlocked { unlocked } else { offer }
        }
        .padding(26)
        .frame(width: 540)
        .background(Palette.panel)
        .animation(.smooth(duration: 0.25), value: purchases.step)
        .background(AllowsQuitting())
        .task { await purchases.loadProduct() }
    }

    private var unlocked: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(Palette.accent)
            Text("Pro is unlocked").font(.system(size: 22, weight: .semibold))
            Text("Full size and whole folders are ready. Thank you for supporting OpenRestore.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Start Restoring") { dismiss() }.buttonStyle(Primary()).keyboardShortcut(.defaultAction).padding(.top, 8)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
    }

    private var isWaiting: Bool { purchases.step != .offering }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("OpenRestore Pro").font(.system(size: 22, weight: .semibold))
                Text("Pay once and keep it. No subscription.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                point("arrow.up.left.and.arrow.down.right", "Full size",
                      "4× and print sizes, up to 7680 pixels on the long side. The free version stops at 1600.")
                point("folder", "Whole folders", "Restore every photo of a folder, overnight if need be. If it's interrupted, it picks up where it stopped.")
            }
            Text("Every model, option and format is in the free version too, and nothing ever gets a watermark.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if isWaiting {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(purchases.step == .buying ? "Waiting for the App Store" : "Looking for your purchase")
                            .font(.system(size: 13, weight: .medium))
                        Text(purchases.step == .buying ? "Apple's payment window can take up to a minute to open."
                             : "Apple may ask you to sign in.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            } else if let message = purchases.message ?? (purchases.product == nil && !purchases.isLoadingProduct
                ? String(localized: "The App Store didn't answer. Check your connection and try again.") : nil) {
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.accent).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Restore Purchase") { Task { await purchases.restore() } }.buttonStyle(Secondary()).disabled(isWaiting)
                Spacer()
                // Closing never cancels a purchase: if it goes through, Pro unlocks all the same.
                Button(isWaiting ? "Close" : "Not Now") { dismiss() }.buttonStyle(Secondary()).keyboardShortcut(.cancelAction)
                if let product = purchases.product {
                    Button("Buy for \(product.displayPrice)") { Task { await purchases.buy(with: purchase) } }
                        .buttonStyle(Primary()).keyboardShortcut(.defaultAction).disabled(isWaiting)
                } else if purchases.isLoadingProduct {
                    ProgressView().controlSize(.small).frame(width: 60)
                } else {
                    Button("Try Again") { Task { await purchases.loadProduct() } }.buttonStyle(Primary())
                }
            }
        }
    }

    private func point(_ symbol: String, _ title: LocalizedStringResource, _ text: LocalizedStringResource) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
