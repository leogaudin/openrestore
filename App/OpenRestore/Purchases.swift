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
    private(set) var isBusy = false
    private(set) var message: String?
    /// Whether the purchase screen is up.
    var isOffering = false
    /// Told whether Pro is owned, whenever that is known or changes.
    @ObservationIgnored private var onChange: (Bool) -> Void = { _ in }
    @ObservationIgnored private var updates: Task<Void, Never>?

    /// Loads the product, learns what is already owned, and listens for purchases made on another Mac.
    func start(onChange: @escaping (Bool) -> Void) async {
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
        onChange(owned)
        if owned { isOffering = false }
    }

    func buy() async {
        guard let product else { return }
        await attempt {
            guard case .success(let result) = try await product.purchase() else { return }
            guard case .verified(let transaction) = result else {
                self.message = "The purchase could not be verified."
                return
            }
            await transaction.finish()
            await self.refresh()
        }
    }

    func restore() async {
        await attempt {
            try await AppStore.sync()
            await self.refresh()
            if self.isOffering { self.message = "No earlier purchase was found for this Apple Account." }
        }
    }

    private func attempt(_ work: () async throws -> Void) async {
        isBusy = true
        message = nil
        defer { isBusy = false }
        do { try await work() } catch StoreKitError.userCancelled {} catch { message = error.localizedDescription }
    }
}

/// What Pro adds, what it costs, and the button to buy it.
struct ProSheet: View {
    let purchases: Purchases
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("OpenRestore Pro").font(.system(size: 22, weight: .semibold))
                Text("Pay once and keep it. No subscription.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                point("arrow.up.left.and.arrow.down.right", "Full size",
                      "4× and print sizes, up to 7680 pixels on the long side. The free version stops at 1600.")
                point("folder", "Whole folders", "Restore every photo of a folder, overnight if need be. It carries on after a quit.")
            }
            Text("Every model, option and format is in the free version too, and nothing ever gets a watermark.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let message = purchases.message ?? (purchases.product == nil && !purchases.isLoadingProduct
                ? "The App Store didn't answer. Check your connection and try again." : nil) {
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.accent).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Restore Purchase") { Task { await purchases.restore() } }.buttonStyle(Secondary())
                Spacer()
                Button("Not Now") { dismiss() }.buttonStyle(Secondary()).keyboardShortcut(.cancelAction)
                if let product = purchases.product {
                    Button("Buy for \(product.displayPrice)") { Task { await purchases.buy() } }
                        .buttonStyle(Primary()).keyboardShortcut(.defaultAction)
                } else if purchases.isLoadingProduct {
                    ProgressView().controlSize(.small).frame(width: 60)
                } else {
                    Button("Try Again") { Task { await purchases.loadProduct() } }.buttonStyle(Primary())
                }
            }
            .disabled(purchases.isBusy)
        }
        .padding(26)
        .frame(width: 480)
        .background(Palette.panel)
        .task { await purchases.loadProduct() }
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(Palette.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
