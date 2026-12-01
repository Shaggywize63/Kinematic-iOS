// One support ticket: where it stands, what was said, and the two things the customer can do about it —
// reply, and rate it once it is finished.
//
// A reply does more than add a line: on a ticket the team marked "waiting on you" it moves back into
// progress, and on a resolved one it reopens it. The server decides that, so this screen just reloads the
// thread it is handed back and shows whatever the status became.

import SwiftUI
import UIKit
import Combine

struct SupportTicketDetailView: View {
    let ticketId: String
    /// The list this came from, so a reply or a rating updates the row behind it too.
    @ObservedObject var listVM: SupportViewModel

    @State private var thread: SupportTicketThread?
    @State private var loadError: String?
    @State private var reply = ""
    @State private var sending = false
    @State private var actionError = ""
    @State private var rating = 0
    @State private var ratingComment = ""
    @State private var showRatingComment = false
    @State private var ratingBusy = false

    private var ticket: SupportTicket? { thread?.ticket }

    var body: some View {
        Group {
            if let ticket = ticket {
                List {
                    Section { header(ticket) }
                    if let note = ticket.resolutionNote, !note.isEmpty {
                        Section("How it was resolved") {
                            Text(note).font(.subheadline)
                        }
                    }
                    if ticket.status.isFinished { Section("How did we do?") { ratingBlock(ticket) } }
                    if !(thread?.attachments.isEmpty ?? true) {
                        Section("Screenshots") { screenshots }
                    }
                    Section("What happened") {
                        Text(ticket.description).font(.subheadline)
                    }
                    Section("Updates") { timeline }
                    Section("Add a reply") { replyBox(ticket) }
                    if !actionError.isEmpty {
                        Section { Text(actionError).font(.footnote).foregroundColor(Brand.red) }
                    }
                }
                .refreshable { await load() }
            } else if let err = loadError {
                ContentUnavailableView {
                    Label("Couldn't load this ticket", systemImage: "exclamationmark.triangle")
                } description: { Text(err) } actions: {
                    Button("Try again") { Task { await load() } }
                }
            } else {
                ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(ticket?.ref ?? "Ticket")
        .navigationBarTitleDisplayMode(.inline)
        .task { if thread == nil { await load() } }
    }

    // MARK: - Pieces

    private func header(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(ticket.subject).font(Brand.Display.semiBold(18))
            HStack(spacing: 8) {
                SupportStatusChip(status: ticket.status)
                Text(ticket.category.shortLabel)
                    .font(.caption2).foregroundColor(.secondary)
                if let area = ticket.area {
                    Text("· \(area.label)").font(.caption2).foregroundColor(.secondary)
                }
            }
            if !ticket.platforms.isEmpty {
                Text("Seen on \(ticket.platforms.map(\.label).joined(separator: ", "))")
                    .font(.caption2).foregroundColor(.secondary)
            }
            Text("Raised \(SupportTime.ist(ticket.createdAt))")
                .font(.caption2).foregroundColor(.secondary)
            if ticket.status == .waiting_on_customer {
                Text("We need something from you before we can carry on — reply below and we'll pick it straight back up.")
                    .font(.footnote)
                    .foregroundColor(Brand.caution)
            }
        }
        .padding(.vertical, 2)
    }

    private var screenshots: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(thread?.attachments ?? []) { shot in
                    // A signed link lasts about ten minutes; a nil url means the object has gone, so the
                    // name shows without pretending it can be opened.
                    if let link = shot.url, let url = URL(string: link) {
                        Link(destination: url) {
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                case .failure:
                                    Image(systemName: "photo").foregroundColor(.secondary)
                                default:
                                    ProgressView()
                                }
                            }
                            .frame(width: 92, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Brand.rule, lineWidth: 1))
                        }
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: "photo.badge.exclamationmark").foregroundColor(.secondary)
                            Text("unavailable").font(.caption2).foregroundColor(.secondary)
                        }
                        .frame(width: 92, height: 92)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Brand.stone))
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var timeline: some View {
        ForEach(thread?.events ?? []) { event in
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(event.isTeam ? Brand.red : Brand.info)
                        .frame(width: 6, height: 6)
                    Text(event.headline)
                        .font(Brand.Body.semiBold(12.5))
                    Spacer(minLength: 0)
                    Text(SupportTime.istRelative(event.createdAt))
                        .font(.caption2).foregroundColor(.secondary)
                }
                if let body = event.body, !body.isEmpty {
                    Text(body)
                        .font(.subheadline)
                        .padding(.leading, 12)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func replyBox(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Anything to add?", text: $reply, axis: .vertical)
                .lineLimit(2...6)
            HStack {
                if ticket.status.isFinished {
                    Text("A reply reopens this ticket.")
                        .font(.caption2).foregroundColor(.secondary)
                }
                Spacer()
                Button(sending ? "Sending…" : "Send reply") { Task { await send() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.red)
                    .disabled(sending || reply.trimmingCharacters(in: .whitespacesAndNewlines).count < 2)
            }
        }
        .padding(.vertical, 2)
    }

    private func ratingBlock(_ ticket: SupportTicket) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let given = ticket.csatRating, given > 0, !showRatingComment {
                HStack(spacing: 8) {
                    stars(given, interactive: false)
                    Text(SupportCSAT.label(given)).font(.footnote).foregroundColor(.secondary)
                    Spacer()
                    Button("Change") {
                        rating = given
                        ratingComment = ticket.csatComment ?? ""
                        showRatingComment = true
                    }
                    .font(.footnote)
                }
                if let comment = ticket.csatComment, !comment.isEmpty {
                    Text("“\(comment)”").font(.footnote).foregroundColor(.secondary)
                }
            } else {
                stars(rating, interactive: true)
                if rating > 0 {
                    Text(SupportCSAT.label(rating)).font(.footnote).foregroundColor(.secondary)
                    TextField("Anything you'd like us to know? (optional)", text: $ratingComment, axis: .vertical)
                        .lineLimit(1...4)
                    Button(ratingBusy ? "Sending…" : "Send rating") { Task { await rate() } }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.red)
                        .disabled(ratingBusy)
                } else {
                    Text("Tap a star. It takes a second and we read all of them.")
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func stars(_ value: Int, interactive: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(1...SupportCSAT.max, id: \.self) { index in
                Image(systemName: index <= value ? "star.fill" : "star")
                    .font(.system(size: interactive ? 22 : 14))
                    .foregroundColor(index <= value ? Brand.caution : .secondary)
                    .onTapGesture { if interactive { rating = index } }
                    .accessibilityLabel("\(index) star\(index == 1 ? "" : "s")")
            }
        }
    }

    // MARK: - Actions

    private func load() async {
        loadError = nil
        do {
            let fetched = try await SupportAPI.shared.thread(ticketId)
            thread = fetched
            rating = fetched.ticket.csatRating ?? 0
            ratingComment = fetched.ticket.csatComment ?? ""
            listVM.replace(fetched.ticket)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func send() async {
        let body = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        actionError = ""
        sending = true
        defer { sending = false }
        do {
            let updated = try await SupportAPI.shared.reply(ticketId, body: body)
            thread = updated
            listVM.replace(updated.ticket)
            reply = ""
        } catch {
            actionError = error.localizedDescription
        }
    }

    private func rate() async {
        guard rating > 0 else { return }
        actionError = ""
        ratingBusy = true
        defer { ratingBusy = false }
        do {
            let updated = try await SupportAPI.shared.rate(ticketId, rating: rating, comment: ratingComment)
            thread = updated
            listVM.replace(updated.ticket)
            showRatingComment = false
        } catch {
            actionError = error.localizedDescription
        }
    }
}
