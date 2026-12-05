import SwiftUI

struct ActivitiesView: View {
    @StateObject var vm: ActivitiesViewModel
    /// Settings-driven gate for the Owner filter (`lead_form.owner_assignment`): a client that reserves lead
    /// ownership for admins shows it to admins only.
    @StateObject private var fieldOverrides = LeadFieldOverridesModel()
    @State private var showCompose = false
    /// Whether the compose sheet opens in Schedule (future reminder) or Log
    /// (completed) mode. Set by the "+" menu before the sheet is shown.
    @State private var composeScheduled = false
    @State private var showDateSheet = false
    /// Activity the rep tapped to edit. Drives the edit sheet; nil hides it.
    /// Reps wanted to open an existing activity to enrich notes or change
    /// status — the row was a static badge before, now it's tappable.
    @State private var editingActivity: Activity? = nil
    /// The single "Assigned to" picker's choice while an activity is being edited (non-Spark clients,
    /// admins / managers). nil = unchanged, so the PATCH carries no `assigned_to`.
    @State private var editAssignedTo: String? = nil
    /// The edit sheet's "Linked entity" draft and whether its date was edited (reset each time a sheet opens).
    @State private var editState = ActivityEditState()
    /// Log mode: the optional Scheduled (follow-up) date. nil = no follow-up.
    @State private var followUpAt: Date? = nil
    /// Activity pending deletion confirmation; nil hides the alert.
    @State private var deletingActivity: Activity? = nil
    @State private var layout: Layout = .list
    @State private var calendarMonth: Date = {
        let d = Date()
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
    }()
    // Meeting first — matches the field-force usage pattern and the
    // web dashboard's reordered activity type picker.
    /// The org's activity types (built-ins + custom ones such as "Industry Visit"); the built-in set until loaded.
    @ObservedObject private var typeStore = ActivityTypesStore.shared
    /// Filter chips: "all" + the offered types (the active filter is always kept on the strip).
    private var typeOptions: [String] {
        ["all"] + ActivityTypes.filterSlugs(typeStore.types, ensuring: vm.typeFilter)
    }
    private func chipTitle(_ slug: String) -> String {
        slug == "all" ? "ALL" : typeStore.name(for: slug).uppercased()
    }
    @State private var showLeadPicker = false

    enum Layout: String, CaseIterable, Identifiable { case list, calendar; var id: String { rawValue } }

    init(initialFilter: String = "all") {
        _vm = StateObject(wrappedValue: ActivitiesViewModel(initialFilter: initialFilter))
    }

    /// Bumped after a completion anywhere on this screen, so `SuggestedNextCard`
    /// drops a just-closed activity instead of waiting for its own next mount.
    @State private var suggestionRefresh = 0

    var body: some View {
        VStack(spacing: 0) {
            SuggestedNextCard(refreshToken: suggestionRefresh, onSelect: { beginEditing($0) })
            // Layout picker — list (existing) ↔ calendar (mirrors the web
            // dashboard month grid I shipped earlier). Stays above the
            // type-filter chips so the layout choice persists across
            // filter switches.
            Picker("Layout", selection: $layout) {
                ForEach(Layout.allCases) { l in
                    Text(l.rawValue.capitalized).tag(l)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(typeOptions, id: \.self) { t in
                        Button { vm.typeFilter = t } label: {
                            Text(chipTitle(t))
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(vm.typeFilter == t ? Brand.red : Color(uiColor: .secondarySystemBackground))
                                .foregroundColor(vm.typeFilter == t ? .white : .gray)
                                .cornerRadius(8)
                        }
                    }
                }.padding()
            }

            // Owner + date-range filters (city/state come from the global scope).
            HStack(spacing: 8) {
                // Spark & Ray replace this menu with the User filter below (visible to everyone who can open the page).
                if !SparkJourney.isActive && fieldOverrides.mayChooseLeadOwner && !vm.owners.isEmpty {
                    Menu {
                        Button("All owners") { vm.ownerFilter = "all"; Task { await vm.refresh() } }
                        ForEach(vm.owners) { u in
                            Button(u.displayName) { vm.ownerFilter = u.id; Task { await vm.refresh() } }
                        }
                    } label: {
                        Label(vm.ownerFilter == "all" ? "Owner" : (vm.owners.first { $0.id == vm.ownerFilter }?.displayName ?? "Owner"),
                              systemImage: "person.crop.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Color(uiColor: .secondarySystemBackground))
                            .foregroundColor(vm.ownerFilter == "all" ? .gray : Brand.red)
                            .cornerRadius(8)
                    }
                }
                Button { showDateSheet = true } label: {
                    Label("Dates", systemImage: "calendar")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .foregroundColor(vm.dateFrom != nil || vm.dateTo != nil ? Brand.red : .gray)
                        .cornerRadius(8)
                }
                if vm.dateFrom != nil || vm.dateTo != nil {
                    Button { vm.dateFrom = nil; vm.dateTo = nil; Task { await vm.refresh() } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
                // Search-by-lead chip. Tapping it opens a searchable lead
                // sheet; picking a lead filters the list via .eq(lead_id).
                Button { showLeadPicker = true } label: {
                    Label(vm.leadFilterLabel ?? "Lead", systemImage: "person.crop.rectangle")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .foregroundColor(vm.leadFilterId == nil ? .gray : Brand.red)
                        .cornerRadius(8)
                        .lineLimit(1)
                }
                if vm.leadFilterId != nil {
                    Button {
                        vm.leadFilterId = nil
                        vm.leadFilterLabel = nil
                        Task { await vm.refresh() }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal).padding(.bottom, 4)

            // Spark & Ray: Account + User filters.
            if SparkJourney.isActive { SparkActivityFilterBar(vm: vm) }

            if layout == .list {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if vm.filtered.isEmpty {
                            Text("No activity yet.").foregroundColor(.gray).padding(.top, 60)
                        } else {
                            // ── Today section ────────────────────────────
                            // On-device split — the activities endpoint
                            // doesn't have a `view=today` shortcut, so we
                            // partition the existing payload by whether
                            // due_at / completed_at falls within today's
                            // local calendar day. Keeps the network
                            // round-trip identical to before.
                            let buckets = Self.partitionToday(vm.filtered)
                            if !buckets.today.isEmpty {
                                ActivitySectionHeader(
                                    title: "Today",
                                    count: buckets.today.count,
                                    accent: Brand.red,
                                )
                                ForEach(buckets.today) { a in
                                    activityRow(a)
                                }
                            }
                            if !buckets.rest.isEmpty {
                                ActivitySectionHeader(
                                    title: buckets.today.isEmpty ? "All activity" : "Earlier",
                                    count: buckets.rest.count,
                                    accent: .secondary,
                                )
                                ForEach(buckets.rest) { a in
                                    activityRow(a)
                                }
                            }
                        }
                    }.padding()
                }
                .refreshable { await vm.refresh() }
            } else {
                ActivityCalendar(
                    month: $calendarMonth,
                    activities: vm.filtered,
                    onSetComplete: { act, done in
                        await vm.setCompleted(act, completed: done)
                        suggestionRefresh += 1
                    }
                )
                .padding(.horizontal)
                .padding(.top, 6)
            }
        }
        .navigationTitle("Activities")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(destination: ChatListView()) {
                    Image(systemName: "bubble.left.and.bubble.right")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        composeScheduled = true; followUpAt = nil; showCompose = true
                    } label: { Label("Schedule activity", systemImage: "calendar.badge.plus") }
                    Button {
                        composeScheduled = false; followUpAt = nil; showCompose = true
                    } label: { Label("Log activity", systemImage: "square.and.pencil") }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showCompose) {
            ActivityComposeView(allowLeadPicker: true, scheduled: composeScheduled) { type, subject, desc, imageUrl, when, leadId, customFields in
                if composeScheduled {
                    await vm.schedule(
                        type: type, subject: subject, description: desc,
                        dealId: nil, leadId: leadId, imageUrl: imageUrl, remindAt: when,
                        customFields: customFields
                    )
                } else {
                    await vm.log(
                        type: type, subject: subject, description: desc,
                        dealId: nil, leadId: leadId, imageUrl: imageUrl, completedAt: when,
                        customFields: customFields, followUpAt: followUpAt
                    )
                }
            }
            // Spark & Ray: assignees / product interested / form serial. No effect elsewhere.
            .sparkSubmit { result in
                try await vm.createSpark(result, scheduled: composeScheduled, followUpAt: followUpAt)
            }
            // Log mode: optional "Schedule a follow-up" (Scheduled / due) date next to the Activity date.
            .allowingFollowUp($followUpAt)
        }
        // Edit sheet — tap a row to open the same compose view with
        // the activity's existing subject/type pre-filled, then save
        // patches the row instead of creating a new one.
        .sheet(item: $editingActivity) { act in
            editSheet(for: act)
        }
        // Delete confirmation — guards against an accidental long-press.
        .alert("Delete this activity?", isPresented: .init(
            get: { deletingActivity != nil },
            set: { if !$0 { deletingActivity = nil } },
        )) {
            Button("Cancel", role: .cancel) { deletingActivity = nil }
            Button("Delete", role: .destructive) {
                if let id = deletingActivity?.id { Task { await vm.delete(id: id) } } // id is non-optional on Activity but the chain through optional `deletingActivity` keeps it Optional<String> — guard remains required.
                deletingActivity = nil
            }
        } message: {
            Text(deletingActivity?.subject ?? "This activity will be removed from the timeline.")
        }
        // Mark complete / Reopen failure — shows the server's message.
        .activityCompletionAlert($vm.completionError)
        // "Activity logged + follow-up scheduled", or the reason the follow-up could not be created.
        .modifier(ActivitySaveAlerts(vm: vm))
        .sheet(isPresented: $showDateSheet) {
            DateRangeFilterSheet(from: $vm.dateFrom, to: $vm.dateTo, label: "Activity date") {
                Task { await vm.refresh() }
            }
        }
        .sheet(isPresented: $showLeadPicker) {
            LeadSearchPickerSheet { lead in
                vm.leadFilterId = lead.id
                vm.leadFilterLabel = lead.displayName
                Task { await vm.refresh() }
            }
        }
        .task { await vm.refresh(); await vm.loadOwners() }
        .task { await typeStore.load() }
        // Concurrent with the load above, so a non-admin's filter row is not held up behind the list.
        .task { await fieldOverrides.load() }
    }

    /// The edit sheet for a tapped activity — the compose view pre-filled from the row. Kept out of `body`
    /// so the modifier chain there stays short.
    /// Built through `ActivityComposeView.editing` — the same sheet the account detail uses for its rows.
    private func editSheet(for act: Activity) -> ActivityComposeView {
        ActivityComposeView.editing(
            act,
            assignedToSelection: $editAssignedTo,
            editState: $editState,
            onSave: { type, subject, desc, imageUrl, when, customFields, assignment, linkPatch in
                // Activity.id is non-optional in the model — pass it straight through without a guard.
                // `when` is nil unless the date was edited; `linkPatch` is empty unless the link changed.
                await vm.update(
                    id: act.id, type: type, subject: subject, description: desc, imageUrl: imageUrl,
                    completedAt: when, customFields: customFields, assignment: assignment, linkPatch: linkPatch
                )
            },
            onSparkSave: { result in
                try await vm.updateSpark(existing: act, result)
            }
        )
    }

    /// Open the edit sheet for `a` with no pending assignee change left over from an earlier edit.
    private func beginEditing(_ a: Activity) {
        editAssignedTo = nil
        editState = ActivityEditState(activity: a)
        editingActivity = a
    }

    /// Activity row with tap-to-edit and long-press context menu.
    /// The row itself stays read-only at-a-glance; tap opens the
    /// compose view pre-filled for editing, long-press surfaces a
    /// Delete action behind a confirmation alert so a misfire on a
    /// crowded screen can't silently remove a logged call. The card's own
    /// Mark complete / Reopen button is a real Button, so tapping it does not
    /// also open the editor via the row's tap gesture.
    @ViewBuilder
    private func activityRow(_ a: Activity) -> some View {
        ActivityTimelineItem(
            activity: a,
            onSetComplete: { act, done in
                await vm.setCompleted(act, completed: done)
                suggestionRefresh += 1
            }
        )
            .contentShape(Rectangle())
            .onTapGesture { beginEditing(a) }
            .contextMenu {
                Button { beginEditing(a) } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { deletingActivity = a } label: { Label("Delete", systemImage: "trash") }
            }
    }
}

/**
 * Month-pivoted agenda view of activities. Mirrors the web dashboard's
 * calendar layout at narrow widths — every day in the visible month with
 * at least one activity becomes a stacked card listing its rows. Today's
 * card carries a primary-coloured left rail so it's findable without
 * scrolling. A 7-column grid would scrunch beyond use on a phone, so we
 * skip it on mobile entirely.
 *
 * Activities are bucketed by completed_at (else due_at); activities with
 * neither date drop off the calendar but stay visible in the list view.
 */
struct ActivityCalendar: View {
    @Binding var month: Date
    let activities: [Activity]
    /// Forwarded to each day card's activity row (Mark complete / Reopen).
    var onSetComplete: ((Activity, Bool) async -> Void)? = nil

    private var cal: Calendar { Calendar(identifier: .gregorian) }

    /// Map of YYYY-MM-DD → activities for fast cell lookups.
    private var byDay: [Date: [Activity]] {
        var out: [Date: [Activity]] = [:]
        let f = ISO8601DateFormatter()
        for a in activities {
            let iso = a.completedAt ?? a.dueAt
            guard let iso, let d = f.date(from: iso) ?? parseLooseISO(iso) else { continue }
            let key = cal.startOfDay(for: d)
            out[key, default: []].append(a)
        }
        return out
    }

    private var monthDays: [Date] {
        guard let interval = cal.dateInterval(of: .month, for: month) else { return [] }
        var d = interval.start
        var out: [Date] = []
        while d < interval.end {
            out.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? interval.end
        }
        return out
    }

    private var monthLabel: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.dateFormat = "MMMM yyyy"
        return f.string(from: month)
    }

    private func goPrev() {
        if let d = cal.date(byAdding: .month, value: -1, to: month) { month = d }
    }
    private func goNext() {
        if let d = cal.date(byAdding: .month, value: 1, to: month) { month = d }
    }
    private func goToday() {
        let now = Date()
        month = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
    }

    var body: some View {
        VStack(spacing: 10) {
            // Header: prev / month label / next / today.
            HStack(spacing: 6) {
                Button(action: goPrev) {
                    Image(systemName: "chevron.left")
                        .foregroundColor(.primary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .cornerRadius(6)
                }
                Text(monthLabel)
                    .font(.system(size: 14, weight: .bold))
                    .frame(minWidth: 160)
                Button(action: goNext) {
                    Image(systemName: "chevron.right")
                        .foregroundColor(.primary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color(uiColor: .secondarySystemBackground))
                        .cornerRadius(6)
                }
                Button("Today", action: goToday)
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .background(Color(uiColor: .secondarySystemBackground))
                    .foregroundColor(.primary)
                    .cornerRadius(6)
                Spacer()
            }

            // Body: agenda stack of days that have activities.
            let populated = monthDays
                .map { d -> (Date, [Activity]) in (d, byDay[cal.startOfDay(for: d)] ?? []) }
                .filter { !$0.1.isEmpty }
            if populated.isEmpty {
                Text("No activities in this month.")
                    .foregroundColor(.gray)
                    .font(.caption)
                    .padding(.top, 24)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(populated, id: \.0) { day, list in
                            DayCard(day: day, activities: list, onSetComplete: onSetComplete)
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
        }
    }

    /// Some backend rows return ISO with fractional seconds the standard
    /// formatter rejects; fall back to a loose parser so cells don't
    /// silently drop activities.
    private func parseLooseISO(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: iso)
    }
}

private struct DayCard: View {
    let day: Date
    let activities: [Activity]
    var onSetComplete: ((Activity, Bool) async -> Void)? = nil

    private var cal: Calendar { Calendar(identifier: .gregorian) }
    private var isToday: Bool { cal.isDateInToday(day) }
    private var dayLabel: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IN")
        f.dateFormat = "EEE, d MMM"
        return f.string(from: day)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(dayLabel)
                    .font(.system(size: 13, weight: .black))
                    .foregroundColor(isToday ? Brand.red : .primary)
                if isToday {
                    Text("· TODAY")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Brand.red)
                }
                Spacer()
                Text("\(activities.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
            }

            ForEach(activities) { a in
                ActivityTimelineItem(activity: a, onSetComplete: onSetComplete)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(uiColor: .secondarySystemBackground))
        )
        .overlay(alignment: .leading) {
            if isToday {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Brand.red)
                    .frame(width: 4)
            }
        }
    }
}

// MARK: - Today partition + section header

extension ActivitiesView {
    /// Splits the activity list into "today" vs "everything else" using the
    /// device's local calendar. Today buckets by `completedAt` if present,
    /// else `dueAt`, else `createdAt` — the same fallback the timeline item
    /// uses for its date suffix, so the split feels consistent with what
    /// the row labels say.
    static func partitionToday(_ activities: [Activity]) -> (today: [Activity], rest: [Activity]) {
        let cal = Calendar.current
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFallback = ISO8601DateFormatter()

        func date(for a: Activity) -> Date? {
            let raw = a.completedAt ?? a.dueAt ?? a.createdAt
            guard let raw, !raw.isEmpty else { return nil }
            return iso.date(from: raw) ?? isoFallback.date(from: raw)
        }

        var today: [Activity] = []
        var rest: [Activity] = []
        for a in activities {
            if let d = date(for: a), cal.isDateInToday(d) {
                today.append(a)
            } else {
                rest.append(a)
            }
        }
        return (today, rest)
    }
}

private struct ActivitySectionHeader: View {
    let title: String
    let count: Int
    let accent: Color

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.primary)
            Text("\(count)")
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .foregroundColor(accent == .secondary ? .secondary : .white)
                .background(
                    Capsule().fill(accent == .secondary ? Color(uiColor: .tertiarySystemFill) : accent)
                )
            Spacer()
        }
        .padding(.top, 4)
    }
}

/// The "Saved" (activity logged + follow-up scheduled) and "Couldn't save" alerts of the Activities screen,
/// kept out of `ActivitiesView.body` so its modifier chain stays short.
private struct ActivitySaveAlerts: ViewModifier {
    @ObservedObject var vm: ActivitiesViewModel

    func body(content: Content) -> some View {
        content
            .alert("Saved", isPresented: Binding(
                get: { vm.successMessage != nil },
                set: { if !$0 { vm.successMessage = nil } }
            )) {
                Button("OK", role: .cancel) { vm.successMessage = nil }
            } message: { Text(vm.successMessage ?? "") }
            .alert("Couldn't save", isPresented: Binding(
                get: { vm.saveError != nil },
                set: { if !$0 { vm.saveError = nil } }
            )) {
                Button("OK", role: .cancel) { vm.saveError = nil }
            } message: { Text(vm.saveError ?? "") }
    }
}
