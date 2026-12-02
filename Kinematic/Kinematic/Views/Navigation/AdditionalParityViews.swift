import SwiftUI
import Foundation
import Combine

// MARK: - API helper for parity views
// These views need ad-hoc API access. We replicate the auth pattern from
// KinematicRepository.performRequest (Bearer + X-Org-Id) without coupling to
// the private method.

/// Production API base. Mirrors `KinematicRepository.baseURL`.
/// Keep these two constants in sync if the backend host moves.
private let kParityBaseURL = "https://api.kinematicapp.com/api/v1"

private enum ParityAPI {
    /// GET / DELETE / no-body variant.
    /// `T: Codable` (not just `Decodable`) because the project's
    /// `ApiResponse<T>` wrapper is declared `<T: Codable>` and we decode
    /// into it below.
    static func request<T: Codable>(
        path: String,
        method: String = "GET",
        as: T.Type
    ) async -> T? {
        return await send(path: path, method: method, bodyData: nil, as: T.self)
    }

    /// POST / PATCH / PUT variant — body is a concrete Encodable type.
    static func request<T: Codable, B: Encodable>(
        path: String,
        method: String,
        body: B,
        as: T.Type
    ) async -> T? {
        let bodyData = try? JSONEncoder().encode(body)
        return await send(path: path, method: method, bodyData: bodyData, as: T.self)
    }

    private static func send<T: Codable>(
        path: String,
        method: String,
        bodyData: Data?,
        as: T.Type
    ) async -> T? {
        guard let url = URL(string: "\(kParityBaseURL)\(path)") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let proj = Session.project, !proj.isEmpty { req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        if let orgId = Session.currentUser?.orgId {
            req.setValue(orgId, forHTTPHeaderField: "X-Org-Id")
        }
        if let bodyData = bodyData {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData
        }
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            // Backend wraps responses as { success, data, ... }
            if let wrapper = try? JSONDecoder().decode(ApiResponse<T>.self, from: data) {
                return wrapper.data
            }
            return try? JSONDecoder().decode(T.self, from: data)
        } catch {
            print("ParityAPI \(method) \(path) failed: \(error)")
            return nil
        }
    }
}

// MARK: - Leaderboard

struct LeaderboardEntry: Codable, Identifiable {
    let id: String?
    let user_id: String?
    let name: String?
    let employee_id: String?
    let zone: String?
    let score: Double?
    let tff: Int?
    let engagements: Int?
    let rank: Int?
}

@MainActor
class LeaderboardViewModel: ObservableObject {
    @Published var entries: [LeaderboardEntry] = []
    @Published var isLoading = false

    func load() async {
        isLoading = true
        defer { isLoading = false }
        if let result: [LeaderboardEntry] = await ParityAPI.request(path: "/leaderboard", as: [LeaderboardEntry].self) {
            entries = result
        }
    }
}

struct LeaderboardView: View {
    @StateObject var vm = LeaderboardViewModel()
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if vm.isLoading && vm.entries.isEmpty {
                    ProgressView().tint(.red).padding(.top, 40)
                } else if vm.entries.isEmpty {
                    emptyState
                } else {
                    ForEach(Array(vm.entries.enumerated()), id: \.element.id) { index, entry in
                        LeaderboardRow(rank: entry.rank ?? (index + 1), entry: entry)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .navigationTitle("Leaderboard")
        .task { await vm.load() }
        .refreshable { await vm.load() }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "trophy.fill").font(.system(size: 50)).foregroundColor(.yellow.opacity(0.4))
            Text("No leaderboard data yet").font(.subheadline).foregroundColor(.gray)
        }.frame(maxWidth: .infinity).padding(.top, 80)
    }
}

private struct LeaderboardRow: View {
    let rank: Int
    let entry: LeaderboardEntry
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(rankColor.opacity(0.15)).frame(width: 38, height: 38)
                Text("\(rank)").font(.system(size: 14, weight: .black)).foregroundColor(rankColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name ?? "Unknown").font(.subheadline).fontWeight(.bold)
                if let zone = entry.zone, !zone.isEmpty {
                    Text(zone).font(.caption2).foregroundColor(.gray)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.tff ?? entry.engagements ?? 0)").font(.system(size: 16, weight: .black)).foregroundColor(.green)
                Text("TFF").font(.caption2).foregroundColor(.gray)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemBackground))
        .cornerRadius(14)
    }
    private var rankColor: Color {
        switch rank { case 1: return .yellow; case 2: return .gray; case 3: return .orange; default: return .blue }
    }
}

// MARK: - Notifications

struct AppNotification: Identifiable {
    let id: String
    let title: String
    let body: String
    var is_read: Bool
    let created_at: String?
    let type: String?
    /// The row's `data` as a flat payload (`kind`, `lead_id`, …) — what `NotificationRoute` routes on.
    var payload: [String: String] = [:]
}

@MainActor
class NotificationsViewModel: ObservableObject {
    @Published var items: [AppNotification] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Hit the raw endpoint and decode tolerantly so a single odd field
        // (enum value, missing column, etc.) doesn't blank the whole list.
        let baseURL = "https://api.kinematicapp.com/api/v1"
        guard let url = URL(string: "\(baseURL)/notifications") else {
            errorMessage = "Bad URL"
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(Session.sharedToken)", forHTTPHeaderField: "Authorization")
        if let proj = Session.project, !proj.isEmpty { req.setValue(proj, forHTTPHeaderField: "X-Kinematic-Project") }
        if let orgId = Session.currentUser?.orgId {
            req.setValue(orgId, forHTTPHeaderField: "X-Org-Id")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                errorMessage = "Server returned \(status)"
                return
            }
            // Backend wraps responses as { success, data: [...] }, but we
            // also accept a bare top-level array to stay forgiving.
            let json = try JSONSerialization.jsonObject(with: data, options: [])
            let arr: [Any]
            if let dict = json as? [String: Any], let inner = dict["data"] as? [Any] {
                arr = inner
            } else if let direct = json as? [Any] {
                arr = direct
            } else {
                errorMessage = "Unexpected response shape"
                return
            }
            items = arr.compactMap { row in
                guard let r = row as? [String: Any] else { return nil }
                let id = (r["id"] as? String) ?? UUID().uuidString
                return AppNotification(
                    id: id,
                    title: (r["title"] as? String) ?? "Notification",
                    body:  (r["body"]  as? String) ?? "",
                    is_read: (r["is_read"] as? Bool) ?? false,
                    created_at: r["created_at"] as? String,
                    type:       r["type"] as? String,
                    payload:    NotificationRoute.payload(fromJSON: (r["data"] as? [String: Any]) ?? [:])
                )
            }
        } catch {
            errorMessage = "Couldn't load notifications: \(error.localizedDescription)"
        }
    }

    func markAllRead() async {
        struct Body: Encodable { let all: Bool = true }
        _ = await ParityAPI.request(path: "/notifications/read", method: "PATCH", body: Body(), as: [String: String].self)
        await load()
    }

    /// Mark one notification read (optimistic) — called when a row is opened.
    func markRead(id: String) async {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].is_read else { return }
        items[i].is_read = true
        _ = await ParityAPI.request(path: "/notifications/\(id)/read", method: "PATCH", as: [String: String].self)
    }

    func clearAll() async {
        // Optimistic clear so the list empties immediately; the server delete
        // is fire-and-forget. If it fails the next load() will repopulate.
        items = []
        _ = await ParityAPI.request(path: "/notifications/clear", method: "DELETE", as: [String: String].self)
    }

    func deleteOne(id: String) async {
        items.removeAll { $0.id == id }
        _ = await ParityAPI.request(path: "/notifications/item/\(id)", method: "DELETE", as: [String: String].self)
    }
}

struct NotificationsView: View {
    @StateObject var vm = NotificationsViewModel()
    @EnvironmentObject var appState: KiniAppState
    @State private var showClearConfirm = false

    /// A row opens the same screen a tap on its push would (see `NotificationRoute`). A kind
    /// with no screen of its own stays a plain row.
    @ViewBuilder
    private func rowView(_ n: AppNotification) -> some View {
        if let target = NotificationRoute.resolve(n.payload) {
            if target == .checkIn {
                // Attendance is a tab, not a pushed screen: close this list and select it.
                Button {
                    Task { await vm.markRead(id: n.id) }
                    appState.open(.checkIn)
                } label: {
                    NotificationRow(n: n)
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    NotificationDestinationView(target: target)
                        .onAppear { Task { await vm.markRead(id: n.id) } }
                } label: {
                    NotificationRow(n: n)
                }
            }
        } else {
            NotificationRow(n: n)
        }
    }
    var body: some View {
        Group {
            if vm.isLoading && vm.items.isEmpty {
                ProgressView().tint(.red)
            } else if let err = vm.errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 44))
                        .foregroundColor(.orange)
                    Text(err).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal, 32)
                    Button("Retry") { Task { await vm.load() } }.buttonStyle(.borderedProminent).tint(.red)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if vm.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "bell.slash.fill").font(.system(size: 44)).foregroundColor(.gray.opacity(0.4))
                    Text("You're all caught up").font(.subheadline).foregroundColor(.gray)
                    Text("Pull down to refresh").font(.caption2).foregroundColor(.gray.opacity(0.7))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(vm.items) { n in
                        rowView(n)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Task { await vm.deleteOne(id: n.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Notifications")
        .toolbar {
            if !vm.items.isEmpty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            Task { await vm.markAllRead() }
                        } label: {
                            Label("Mark all read", systemImage: "checkmark.circle")
                        }
                        Button(role: .destructive) {
                            showClearConfirm = true
                        } label: {
                            Label("Clear all", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog(
            "Clear all notifications?",
            isPresented: $showClearConfirm,
            titleVisibility: .visible
        ) {
            Button("Clear all", role: .destructive) {
                Task { await vm.clearAll() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This removes every notification from your inbox. It cannot be undone.")
        }
        .task { await vm.load() }
        .refreshable { await vm.load() }
    }
}

private struct NotificationRow: View {
    let n: AppNotification

    /// ISO timestamp -> a date/time in the device's own zone.
    ///
    /// This used to print `ts.prefix(16)` with the "T" swapped out, i.e. the raw
    /// UTC instant the API returns — so a notification always read hours behind
    /// the phone's clock. Falls back to the old truncation only when the string
    /// will not parse as ISO.
    static func stamp(_ iso: String) -> String {
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = withFractional.date(from: iso) ?? ISO8601DateFormatter().date(from: iso) else {
            return String(iso.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }
        let out = DateFormatter()
        out.dateStyle = .medium
        out.timeStyle = .short
        return out.string(from: date)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(n.is_read ? Color.gray.opacity(0.3) : Color.blue).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(n.title).font(.subheadline).fontWeight(n.is_read ? .regular : .bold)
                if !n.body.isEmpty {
                    Text(n.body).font(.caption).foregroundColor(.gray)
                }
                if let ts = n.created_at {
                    Text(Self.stamp(ts))
                        .font(.caption2).foregroundColor(.gray.opacity(0.7))
                }
            }
            Spacer()
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Grievance

@MainActor
class GrievanceViewModel: ObservableObject {
    @Published var category: String = "harassment"
    @Published var description: String = ""
    @Published var isAnonymous: Bool = false
    @Published var isSubmitting = false
    @Published var success = false
    @Published var error: String?

    let categories = ["harassment", "discrimination", "safety", "compensation", "policy", "other"]

    func submit() async {
        guard description.trimmingCharacters(in: .whitespacesAndNewlines).count >= 10 else {
            error = "Please describe your grievance (10+ characters)"
            return
        }
        isSubmitting = true
        error = nil
        defer { isSubmitting = false }
        struct Body: Encodable {
            let category: String
            let description: String
            let is_anonymous: Bool
        }
        let payload = Body(category: category, description: description, is_anonymous: isAnonymous)
        if let _: [String: String] = await ParityAPI.request(path: "/grievances", method: "POST", body: payload, as: [String: String].self) {
            success = true
            description = ""
        } else {
            error = "Failed to submit. Please try again."
        }
    }
}

struct GrievanceView: View {
    @StateObject var vm = GrievanceViewModel()
    var body: some View {
        Form {
            Section(header: Text("Category")) {
                Picker("Category", selection: $vm.category) {
                    ForEach(vm.categories, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            Section(header: Text("Description")) {
                TextEditor(text: $vm.description).frame(minHeight: 140)
            }
            Section {
                Toggle("Submit anonymously", isOn: $vm.isAnonymous)
            }
            if let err = vm.error {
                Text(err).foregroundColor(.red).font(.caption)
            }
            if vm.success {
                Text("Submitted. HR will review and respond.").foregroundColor(.green).font(.caption)
            }
            Section {
                Button(action: { Task { await vm.submit() } }) {
                    HStack {
                        if vm.isSubmitting { ProgressView().tint(.white) }
                        Text(vm.isSubmitting ? "Submitting…" : "Submit Grievance")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color.red)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .disabled(vm.isSubmitting)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Grievance")
    }
}

// MARK: - Visit Log

struct VisitLogEntry: Codable, Identifiable {
    let id: String
    let executive_id: String?
    let executive_name: String?
    let outlet_name: String?
    let rating: String?
    let remarks: String?
    let created_at: String?
}

@MainActor
class VisitLogViewModel: ObservableObject {
    @Published var entries: [VisitLogEntry] = []
    @Published var isLoading = false

    func load() async {
        isLoading = true
        defer { isLoading = false }
        if let result: [VisitLogEntry] = await ParityAPI.request(path: "/visits/team", as: [VisitLogEntry].self) {
            entries = result
        } else if let myList: [VisitLogEntry] = await ParityAPI.request(path: "/visits", as: [VisitLogEntry].self) {
            entries = myList
        }
    }
}

struct VisitLogView: View {
    @StateObject var vm = VisitLogViewModel()
    var body: some View {
        Group {
            if vm.isLoading && vm.entries.isEmpty {
                ProgressView().tint(.red)
            } else if vm.entries.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle").font(.system(size: 50)).foregroundColor(.gray.opacity(0.4))
                    Text("No visit logs yet").font(.subheadline).foregroundColor(.gray)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.entries) { e in VisitLogRow(e: e) }.listStyle(.plain)
            }
        }
        .navigationTitle("Visit Log")
        .task { await vm.load() }
        .refreshable { await vm.load() }
    }
}

private struct VisitLogRow: View {
    let e: VisitLogEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(e.outlet_name ?? "Visit").font(.subheadline).fontWeight(.semibold)
                Spacer()
                if let r = e.rating { ratingBadge(r) }
            }
            if let exec = e.executive_name { Text(exec).font(.caption).foregroundColor(.gray) }
            if let remarks = e.remarks, !remarks.isEmpty { Text(remarks).font(.caption2).foregroundColor(.secondary) }
        }
        .padding(.vertical, 4)
    }
    private func ratingBadge(_ rating: String) -> some View {
        let color: Color = {
            switch rating { case "excellent": return .green; case "good": return .blue; case "average": return .orange; default: return .red }
        }()
        return Text(rating.capitalized).font(.caption2).fontWeight(.semibold).padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15)).foregroundColor(color).cornerRadius(6)
    }
}

// MARK: - Stock / Inventory

struct StockItem: Codable, Identifiable {
    let id: String
    let item_name: String?
    let sku: String?
    let quantity: Int?
    let quantity_accepted: Int?
    let status: String?
    let allocated_at: String?
}

@MainActor
class StockViewModel: ObservableObject {
    @Published var items: [StockItem] = []
    @Published var isLoading = false

    func load() async {
        isLoading = true
        defer { isLoading = false }
        if let result: [StockItem] = await ParityAPI.request(path: "/stock/my", as: [StockItem].self) {
            items = result
        }
    }

    func updateItem(_ item: StockItem, status: String) async {
        struct Body: Encodable { let status: String }
        _ = await ParityAPI.request(path: "/stock/items/\(item.id)", method: "PATCH", body: Body(status: status), as: [String: String].self)
        await load()
    }
}

struct StockView: View {
    @StateObject var vm = StockViewModel()
    var body: some View {
        Group {
            if vm.isLoading && vm.items.isEmpty {
                ProgressView().tint(.red)
            } else if vm.items.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox").font(.system(size: 50)).foregroundColor(.gray.opacity(0.4))
                    Text("No stock allocations").font(.subheadline).foregroundColor(.gray)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(vm.items) { item in StockRow(item: item, vm: vm) }
                }.listStyle(.plain)
            }
        }
        .navigationTitle("Stock")
        .task { await vm.load() }
        .refreshable { await vm.load() }
    }
}

private struct StockRow: View {
    let item: StockItem
    @ObservedObject var vm: StockViewModel
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.item_name ?? "Item").font(.subheadline).fontWeight(.semibold)
                HStack(spacing: 8) {
                    if let sku = item.sku { Text(sku).font(.caption2).foregroundColor(.gray) }
                    if let q = item.quantity { Text("Qty: \(q)").font(.caption2).foregroundColor(.gray) }
                }
                if let s = item.status { statusBadge(s) }
            }
            Spacer()
            if (item.status ?? "").lowercased() == "pending" {
                HStack(spacing: 6) {
                    Button { Task { await vm.updateItem(item, status: "accepted") } } label: {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    }
                    Button { Task { await vm.updateItem(item, status: "rejected") } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                    }
                }.buttonStyle(.borderless)
            }
        }
    }
    private func statusBadge(_ s: String) -> some View {
        let c: Color = { switch s.lowercased() { case "accepted": return .green; case "rejected": return .red; case "partially_accepted": return .orange; default: return .blue } }()
        return Text(s.capitalized).font(.caption2).fontWeight(.semibold).padding(.horizontal, 6).padding(.vertical, 2)
            .background(c.opacity(0.15)).foregroundColor(c).cornerRadius(4)
    }
}
