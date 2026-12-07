//
//  ProductivityIntegrationsView.swift
//  Kinematic
//
//  Phase 5 of the integrations plan — mobile parity for the per-rep
//  Productivity & Email connections that already exist on the web dashboard
//  (Settings → Integrations). Each rep connects their OWN Google Calendar,
//  Outlook Calendar and Gmail; nothing here is shared org-wide, and
//  disconnecting only affects that person's sync.
//
//  The OAuth consent itself runs in the system browser (there is no in-app
//  web view for it — Google/Microsoft both discourage embedded web views for
//  OAuth), via `openURL`. The browser's final redirect lands on this app's
//  own `kinematic://integrations-connected` URL scheme, which
//  `IntegrationsDeepLink` surfaces back to this view so it refreshes without
//  the person having to pull-to-refresh.
//

import SwiftUI

private struct ProviderDef {
    let provider: IntegrationProvider
    let label: String
    let icon: String
    let color: Color
    /// "calendar" (two-way sync) or "inbox" (Gmail's one-way activity logging)
    /// — drives the subtitle and the disconnect-confirmation copy.
    let kind: Kind
    enum Kind { case calendar, inbox }
}

private let PRODUCTIVITY_PROVIDERS: [ProviderDef] = [
    .init(provider: .google, label: "Google Calendar", icon: "calendar", color: Color(red: 0.26, green: 0.52, blue: 0.96), kind: .calendar),
    .init(provider: .outlook, label: "Outlook Calendar", icon: "calendar.badge.clock", color: Color(red: 0.0, green: 0.47, blue: 0.83), kind: .calendar),
    .init(provider: .gmail, label: "Gmail", icon: "envelope.fill", color: Color(red: 0.92, green: 0.26, blue: 0.21), kind: .inbox),
]

struct ProductivityIntegrationsView: View {
    var body: some View {
        List {
            Section {
                ForEach(PRODUCTIVITY_PROVIDERS, id: \.provider) { def in
                    ProductivityIntegrationRow(def: def)
                }
            } header: {
                Text("Productivity & Email")
            } footer: {
                Text("Each person connects their own account. Disconnecting only affects your own sync.")
            }
        }
        .navigationTitle("Integrations")
    }
}

private struct ProductivityIntegrationRow: View {
    let def: ProviderDef
    @Environment(\.openURL) private var openURL
    @ObservedObject private var deepLink = IntegrationsDeepLink.shared

    @State private var status: IntegrationStatus?
    @State private var busy = false
    @State private var syncing = false
    @State private var confirmingDisconnect = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: def.icon)
                    .foregroundColor(def.color)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(def.label).font(.body).fontWeight(.medium)
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                statusBadge
            }

            HStack(spacing: 10) {
                if let status, status.connected {
                    Button {
                        Task { await sync() }
                    } label: {
                        if syncing { ProgressView().controlSize(.small) } else { Text("Sync now") }
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy || syncing)

                    Button("Disconnect", role: .destructive) { confirmingDisconnect = true }
                        .buttonStyle(.bordered)
                        .disabled(busy || syncing)
                } else if status?.configured != false {
                    Button {
                        Task { await connect() }
                    } label: {
                        if busy { ProgressView().controlSize(.small) } else { Text("Connect") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                }
            }
        }
        .padding(.vertical, 4)
        .task { await reload() }
        .onChange(of: deepLink.pendingRefresh) { _, pending in
            if pending {
                deepLink.consume()
                Task { await reload() }
            }
        }
        .confirmationDialog(
            "Disconnect \(def.label)?",
            isPresented: $confirmingDisconnect,
            titleVisibility: .visible
        ) {
            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(def.kind == .inbox
                 ? "Email threads will stop being logged as activities."
                 : "New activities will stop syncing to this calendar.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var subtitle: String {
        if let status, status.connected { return status.email ?? "Connected" }
        return def.kind == .inbox ? "Per-account email logging" : "Per-account calendar sync"
    }

    @ViewBuilder private var statusBadge: some View {
        if let status {
            if status.connected {
                Text("Connected").font(.caption2).fontWeight(.semibold)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.green.opacity(0.15)).foregroundColor(.green)
                    .clipShape(Capsule())
            } else if status.configured == false {
                Text("Not set up").font(.caption2).fontWeight(.semibold)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.15)).foregroundColor(.orange)
                    .clipShape(Capsule())
            }
        }
    }

    private func reload() async {
        do { status = try await IntegrationsAPI.shared.status(def.provider) }
        catch { status = IntegrationStatus(connected: false, configured: false, email: nil) }
    }

    private func connect() async {
        busy = true
        defer { busy = false }
        do {
            let url = try await IntegrationsAPI.shared.authorizeURL(def.provider)
            openURL(url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func disconnect() async {
        busy = true
        defer { busy = false }
        do {
            try await IntegrationsAPI.shared.disconnect(def.provider)
            await reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func sync() async {
        syncing = true
        defer { syncing = false }
        do {
            let result = try await IntegrationsAPI.shared.sync(def.provider)
            status = IntegrationStatus(connected: result.connected, configured: result.configured, email: status?.email)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
