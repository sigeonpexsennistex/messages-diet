import AppKit
import SwiftUI
import MessagesDietCore

/// The one place to buy Pro, enter a license key, or see that Pro is active.
struct ProSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let reason: String?

    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                SymbolTile(symbol: "checkmark.seal.fill", tint: .dietAccent, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Messages Diet Pro")
                        .font(.title2.weight(.semibold))
                    Text("One-time purchase · \(ProProduct.priceLabel) · no subscription")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let reason {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.isPro {
                activeView
            } else {
                buyView
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear { model.licenseMessage = nil }
        .onDisappear { model.licenseMessage = nil }
    }

    private var buyView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                feature("Search, filter and bulk-select attachments")
                feature("Remove attachments, undo, and restore any earlier batch")
                feature("Collapse duplicate attachments into shared copies")
                feature("Browse the archive with Quick Look")
                feature("Export storage reports as CSV or printable HTML")
            }

            Button {
                NSWorkspace.shared.open(ProProduct.checkoutURL)
            } label: {
                Label("Buy Pro on Gumroad — \(ProProduct.priceLabel)", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Text("Gumroad emails your license key after checkout. No account or subscription.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider()

            Text("Already bought? Activate your license")
                .font(.headline)

            HStack(spacing: 8) {
                TextField("License key from your receipt", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { activate() }
                Button("Activate") { activate() }
                    .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isCheckingLicense)
            }

            if model.isCheckingLicense {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking with Gumroad…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = model.licenseMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var activeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Pro is active on this Mac", systemImage: "checkmark.circle.fill")
                .font(.headline)
                .foregroundStyle(Color.dietAccent)

            if let license = model.license {
                VStack(alignment: .leading, spacing: 3) {
                    if let email = license.email, !email.isEmpty {
                        Text(email)
                            .font(.callout)
                    }
                    Text("Last checked \(license.verifiedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
            }

            Text("Your license is stored on this Mac. Messages Diet checks it with Gumroad at launch without using up an activation.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack {
                Button("Remove License from This Mac") {
                    model.deactivateLicense()
                    dismiss()
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func feature(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "checkmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.dietAccent)
            Text(text)
                .font(.callout)
        }
    }

    private func activate() {
        let submitted = key
        Task { _ = await model.activateLicense(submitted) }
    }
}

/// A small inline line for a Pro-only control that is not available yet.
struct ProUpsellRow: View {
    @EnvironmentObject private var model: AppModel
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock")
                .foregroundStyle(.secondary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("See Pro…") { model.showPaywall() }
                .buttonStyle(.link)
        }
    }
}
