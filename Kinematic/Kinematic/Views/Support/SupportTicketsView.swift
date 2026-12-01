// Help & Support — the person's own tickets.
//
// Same module as the web dashboard's Help & Support and the same tickets: raised here, answered by the
// Kinematic team, and followed by email and push wherever they were raised. The module is ungated (every
// signed-in user can reach it), and it is in beta — the screen says so, without discouraging anyone from
// raising a ticket, because a ticket raised in beta is worked exactly like any other.

import SwiftUI
import UIKit
// Combine is not re-exported by SwiftUI on the Xcode 26 toolchain.
import Combine

// MARK: - View model (shared by the list, the detail and the raise form)

@MainActor
final class SupportViewModel: ObservableObject {
    @Published var tickets: [SupportTicket] = []
    @Published var counts: [String: Int] = [:]
    @Published var didLoad = false
    /// Set when the list could not be loaded, and shown instead of an empty list.
    @Published var loadError: String?
    /// One-off message after an action, success or failure.
    @Published var notice: String?

    private let api = SupportAPI.shared

    /// Which tickets to show. "Open" is everything still being worked; the server decides what counts.
    enum Scope: String, CaseIterable, Identifiable {
        case active = "Open"
        case finished = "Finished"
        case all = "All"
        var id: String { rawValue }

        /// The server's own `status` value for this scope.
        var query: String {
            switch self {
            case .active: return "active"
            case .finished: return "resolved"
            case .all: return "all"
            }
        }
    }

    func load(scope: Scope) async {
        loadError = nil
        do {
            let list = try await api.tickets(status: scope.query)
            tickets = list.tickets
            counts = list.counts
        } catch {
            loadError = error.localizedDescription
        }
        didLoad = true
    }

    /// Put a just-raised ticket at the top without waiting for a refetch, so the person sees their own work.
    func insert(_ ticket: SupportTicket) {
        tickets.removeAll { $0.id == ticket.id }
        tickets.insert(ticket, at: 0)
    }

    /// Replace a row after the detail screen changed it (a reply, a rating).
    func replace(_ ticket: SupportTicket) {
        guard let index = tickets.firstIndex(where: { $0.id == ticket.id }) else { return }
        tickets[index] = ticket
    }
}

// MARK: - List

struct SupportTicketsView: View {
    @StateObject private var vm = SupportViewModel()
    @ObservedObject private var appState = KiniAppState.shared
    @State private var scope: SupportViewModel.Scope = .active
    @State private var showRaise = false
    /// The ticket to open — from a tapped row or a support push.
    @State private var openTicketId: String?

    var body: some View {
        Group {
            if !vm.didLoad {
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = vm.loadError, vm.tickets.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't load your tickets", systemImage: "exclamationmark.triangle")
                } description: { Text(err) } actions: {
                    Button("Try again") { Task { await vm.load(scope: scope) } }
                }
            } else {
                List {
                    Section { betaNote }
                    Section {
                        Picker("Show", selection: $scope) {
                            ForEach(SupportViewModel.Scope.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if vm.tickets.isEmpty {
                        Section { emptyText }
                    } else {
                        Section(scope == .active ? "Open tickets" : "Tickets") {
                            ForEach(vm.tickets) { ticket in
                                SupportTicketRow(ticket: ticket)
                                    .contentShape(Rectangle())
                                    .onTapGesture { openTicketId = ticket.id }
                            }
                        }
                    }
                }
                .refreshable { await vm.load(scope: scope) }
            }
        }
        .navigationTitle("Help & Support")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showRaise = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Raise a ticket")
            }
        }
        .background(
            NavigationLink(isActive: Binding(get: { openTicketId != nil }, set: { if !$0 { openTicketId = nil } })) {
                if let id = openTicketId { SupportTicketDetailView(ticketId: id, listVM: vm) }
            } label: { EmptyView() }
        )
        .task {
            if !vm.didLoad { await vm.load(scope: scope) }
            consumePushTarget()
        }
        .onChange(of: scope) { _, newScope in Task { await vm.load(scope: newScope) } }
        .onChange(of: appState.pendingSupportTicketId) { _, _ in consumePushTarget() }
        .sheet(isPresented: $showRaise) {
            RaiseTicketView { raised in
                vm.insert(raised)
                vm.notice = "Raised as \(raised.ref). We'll email you as it moves."
                openTicketId = raised.id
            }
        }
        .alert("Support", isPresented: Binding(get: { vm.notice != nil }, set: { if !$0 { vm.notice = nil } })) {
            Button("OK") { vm.notice = nil }
        } message: { Text(vm.notice ?? "") }
    }

    /// Beta, said plainly: people should still raise tickets, and they are worked the same way.
    private var betaNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundColor(Brand.red)
                .font(.system(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("Support is in beta")
                        .font(Brand.Body.semiBold(14))
                    Text("BETA")
                        .font(Brand.Mono.bold(9))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Brand.red.opacity(0.12))
                        .foregroundColor(Brand.red)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Text("Raise tickets as normal — they reach the same team and are worked the same way. We reply here, by email and on WhatsApp.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var emptyText: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scope == .active ? "No open tickets." : "Nothing here yet.")
                .font(Brand.Body.semiBold(14))
            Text("Tap + to tell us what isn't working, ask a how-to question, or request something. Add a screenshot and we'll see exactly what you see.")
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 2)
    }

    /// A tapped support push names the ticket; open it once and clear the flag.
    private func consumePushTarget() {
        guard let id = appState.pendingSupportTicketId, !id.isEmpty else { return }
        openTicketId = id
        appState.pendingSupportTicketId = nil
    }
}

// MARK: - Row

struct SupportTicketRow: View {
    let ticket: SupportTicket

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(ticket.ref)
                    .font(Brand.Mono.bold(11))
                    .foregroundColor(.secondary)
                SupportStatusChip(status: ticket.status)
                Spacer(minLength: 0)
                if let rating = ticket.csatRating, rating > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "star.fill").font(.system(size: 9))
                        Text("\(rating)").font(Brand.Mono.bold(10))
                    }
                    .foregroundColor(Brand.caution)
                }
            }
            Text(ticket.subject)
                .font(Brand.Body.medium(15))
                .foregroundColor(.primary)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(ticket.category.shortLabel)
                if let area = ticket.area {
                    Text("·")
                    Text(area.label)
                }
                if !ticket.platforms.isEmpty {
                    Text("·")
                    Text(ticket.platforms.map(\.label).joined(separator: ", "))
                }
            }
            .font(.caption2)
            .foregroundColor(.secondary)
            .lineLimit(1)
            Text(SupportTime.istRelative(ticket.updatedAt ?? ticket.createdAt))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Status chip

struct SupportStatusChip: View {
    let status: TicketStatus

    /// Functional palette — product UI, where "resolved" has to read at a glance.
    private var tint: Color {
        switch status {
        case .resolved: return Brand.success
        case .closed, .rejected: return .secondary
        case .waiting_on_customer, .release_pending: return Brand.caution
        default: return Brand.info
        }
    }

    var body: some View {
        Text(status.label.uppercased())
            .font(Brand.Mono.bold(9))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(tint.opacity(0.13))
            .foregroundColor(tint)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
