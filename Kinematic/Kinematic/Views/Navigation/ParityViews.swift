import SwiftUI
import PhotosUI
import Combine

struct BroadcastHubView: View {
    @StateObject var vm = BroadcastHubViewModel()
    
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if vm.isLoading && vm.broadcasts.isEmpty {
                    ProgressView()
                        .padding(.top, 40)
                } else if vm.broadcasts.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "megaphone")
                            .font(.system(size: 48))
                            .foregroundColor(.gray.opacity(0.3))
                        Text("No Announcements")
                            .font(.headline)
                            .foregroundColor(.gray)
                    }
                    .padding(.top, 100)
                } else {
                    ForEach(vm.broadcasts) { b in
                        BroadcastItemView(broadcast: b) { selectedIndex in
                            Task {
                                await vm.submitAnswer(id: b.id, selectedIndex: selectedIndex)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Broadcast Hub")
        .onAppear {
            Task { await vm.refresh() }
        }
    }
}

struct BroadcastItemView: View {
    let broadcast: BroadcastQuestion
    let onAnswer: (Int) -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(broadcast.createdAt?.prefix(10) ?? "Announced")
                    .font(.caption)
                    .foregroundColor(Brand.red)
                
                Spacer()
                
                if broadcast.isUrgent {
                    Text("URGENT")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.red.opacity(0.1))
                        .foregroundColor(.red)
                        .cornerRadius(4)
                }
                
                if broadcast.alreadyAnswered {
                    Text("ANSWERED")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.1))
                        .foregroundColor(.green)
                        .cornerRadius(4)
                }
            }
            
            Text(broadcast.question)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Color(uiColor: .label))
            
            if !broadcast.alreadyAnswered {
                VStack(spacing: 8) {
                    ForEach(0..<broadcast.options.count, id: \.self) { i in
                        Button(action: { onAnswer(i) }) {
                            HStack {
                                Text(broadcast.options[i].label)
                                    .font(.system(size: 14))
                                Spacer()
                                Image(systemName: "circle")
                                    .font(.system(size: 14))
                            }
                            .padding()
                            .background(Color(uiColor: .label).opacity(0.05))
                            .cornerRadius(10)
                            .foregroundColor(Color(uiColor: .label).opacity(0.8))
                        }
                    }
                }
            }
        }
        .padding()
        .liquidGlass()
    }
}

struct LearningHubView: View {
    @StateObject var vm = LearningHubViewModel()
    @State private var selectedCategory = "All"
    @State private var selectedType = "all"
    @State private var openedMaterial: LearningMaterial?
    @Environment(\.openURL) private var openURL

    let types = ["all", "video", "pdf", "image", "link"]

    // PDF / image / video open in an in-app viewer; everything else (link,
    // slides, document) opens externally as before.
    private func openMaterial(_ m: LearningMaterial) {
        switch (m.type ?? "").lowercased() {
        case "pdf", "image", "video":
            openedMaterial = m
        default:
            if let s = m.fileUrl, let url = URL(string: s) { openURL(url) }
        }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Training Progress Card
            if vm.totalMandatoryCount > 0 {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Training Progress")
                                .font(.headline)
                                .foregroundColor(Color(uiColor: .label))
                            Text("\(vm.completedMandatoryCount) of \(vm.totalMandatoryCount) mandatory items completed")
                                .font(.caption)
                                .foregroundColor(Color(uiColor: .secondaryLabel))
                        }
                        Spacer()
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.1), lineWidth: 4)
                                .frame(width: 48, height: 48)
                            Circle()
                                .trim(from: 0, to: vm.progressPercentage)
                                .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .frame(width: 48, height: 48)
                                .rotationEffect(.degrees(-90))
                            
                            Text("\(Int(vm.progressPercentage * 100))%")
                                .font(.system(size: 10, weight: .bold))
                        }
                    }
                    
                    ProgressView(value: vm.progressPercentage)
                        .tint(.green)
                }
                .padding()
                .background(Brand.red.opacity(0.15))
                .cornerRadius(20)
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Brand.red.opacity(0.2), lineWidth: 1))
                .padding()
            }
            
            // Category Filter
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.categories, id: \.self) { cat in
                        FilterChip(title: cat, isSelected: selectedCategory == cat) {
                            selectedCategory = cat
                        }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 8)
            
            // Type Filter (Parity with Android)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(types, id: \.self) { type in
                        Button(action: { selectedType = type }) {
                            Text(type.uppercased())
                                .font(.system(size: 12, weight: .bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selectedType == type ? Color.red : Color(uiColor: .label).opacity(0.05))
                                .foregroundColor(selectedType == type ? .white : .gray)
                                .cornerRadius(8)
                        }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
            
            // Materials List
            ScrollView {
                VStack(spacing: 16) {
                    let filtered = vm.materials.filter { 
                        (selectedCategory == "All" || $0.category == selectedCategory) &&
                        (selectedType == "all" || $0.type?.lowercased() == selectedType)
                    }
                    
                    if vm.isLoading && vm.materials.isEmpty {
                        ProgressView().padding(.top, 40)
                    } else if filtered.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "doc.text.magnifyingglass")
                                .font(.system(size: 40))
                                .foregroundColor(.gray.opacity(0.3))
                            Text("No resources found").foregroundColor(.gray)
                        }
                        .padding(.top, 60)
                    } else {
                        ForEach(filtered) { m in
                            LearningMaterialRow(material: m)
                                .contentShape(Rectangle())
                                .onTapGesture { openMaterial(m) }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("Learning Hub")
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onAppear {
            Task { await vm.refresh() }
        }
        .fullScreenCover(item: $openedMaterial) { material in
            LearningMaterialViewer(material: material)
        }
    }
}

struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(isSelected ? Brand.red.opacity(0.2) : Color(uiColor: .label).opacity(0.05))
                .foregroundColor(isSelected ? Brand.red : .gray)
                .cornerRadius(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(isSelected ? Brand.red.opacity(0.3) : Color.clear, lineWidth: 1)
                )
        }
    }
}

struct LearningMaterialRow: View {
    let material: LearningMaterial
    
    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(colorForType(material.type ?? "").opacity(0.15))
                    .frame(width: 56, height: 56)
                
                Image(systemName: iconForType(material.type ?? ""))
                    .font(.title3)
                    .foregroundColor(colorForType(material.type ?? ""))
            }
            
            VStack(alignment: .leading, spacing: 6) {
                Text(material.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color(uiColor: .label))
                    .lineLimit(2)
                
                HStack(spacing: 8) {
                    Text(material.type?.uppercased() ?? "DOC")
                        .font(.system(size: 10, weight: .black))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(colorForType(material.type ?? "").opacity(0.1))
                        .foregroundColor(colorForType(material.type ?? ""))
                        .cornerRadius(4)
                    
                    if material.isMandatory ?? false {
                        Text("MANDATORY")
                            .font(.system(size: 9, weight: .black))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.15))
                            .foregroundColor(.red)
                            .cornerRadius(4)
                    }
                    
                    Spacer()
                    
                    Text(material.category ?? "General")
                        .font(.system(size: 10))
                        .foregroundColor(.gray)
                }
            }
            
            Spacer()
            
            if material.myProgress?.isCompleted ?? false {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(.green)
                    .font(.system(size: 20))
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.gray.opacity(0.5))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.white.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
        )
    }
    
    private func iconForType(_ type: String) -> String {
        switch type.lowercased() {
        case "video": return "play.circle.fill"
        case "pdf": return "doc.fill"
        case "image": return "photo.fill"
        case "link": return "link"
        default: return "doc.text.fill"
        }
    }
    
    private func colorForType(_ type: String) -> Color {
        switch type.lowercased() {
        case "video": return .red
        case "pdf": return .orange
        case "image": return Brand.red
        case "link": return Brand.red
        default: return .gray
        }
    }
}

// ── NEW PROFILE VIEW (Parity with Android) ─────────────────────

struct ProfileView: View {
    @ObservedObject var appState = KiniAppState.shared
    @State private var user: User? = Session.currentUser
    @State private var pickerItem: PhotosPickerItem?
    @State private var uploading = false
    @State private var avatarOverride: String?   // optimistic URL until refreshMe lands
    @State private var uploadError: String?
    @State private var showRemoveConfirm = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                mainCard
                weeklySummary
                accountDetails
                securityLinks
            }
            .padding(.top, 20)
        }
        .navigationTitle("My Profile")
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task { await handlePick(item: newItem) }
        }
        .alert("Profile photo",
               isPresented: .init(get: { uploadError != nil },
                                  set: { if !$0 { uploadError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(uploadError ?? "") }
        .confirmationDialog("Remove your profile photo?",
                            isPresented: $showRemoveConfirm,
                            titleVisibility: .visible) {
            Button("Remove photo", role: .destructive) {
                Task { await removePhoto() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
    
    private var avatarUrlString: String? {
        avatarOverride ?? user?.avatarUrl
    }

    /// True when there is a photo to show (and therefore to remove). An empty
    /// `avatarOverride` means "removed in this session".
    private var hasPhoto: Bool {
        !(avatarUrlString ?? "").isEmpty
    }

    private var mainCard: some View {
        VStack(spacing: 20) {
            // PhotosPicker wraps the avatar so a tap opens the system
            // photo library. Picked image is compressed + uploaded via
            // the existing KinematicRepository.uploadImage helper, then
            // PATCHed onto /auth/me so the URL persists across sessions.
            PhotosPicker(selection: $pickerItem, matching: .images) {
                avatarStack
            }
            .buttonStyle(.plain)
            .disabled(uploading)
            .overlay(alignment: .bottomTrailing) {
                if uploading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                } else {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Brand.red))
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                }
            }
            .frame(width: 88, height: 88)

            VStack(spacing: 6) {
                Text(user?.name ?? "Field Executive")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(Color(uiColor: .label))
                
                Text(user?.role.uppercased() ?? "FIELD EXECUTIVE")
                    .font(.system(size: 12, weight: .black))
                    .tracking(2)
                    .foregroundColor(.gray)
                
                Text("ACTIVE")
                    .font(.system(size: 10, weight: .black))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.15))
                    .foregroundColor(.green)
                    .cornerRadius(20)
                    .padding(.top, 4)
            }

            if hasPhoto {
                Button {
                    showRemoveConfirm = true
                } label: {
                    Text("Remove photo")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.red)
                }
                .disabled(uploading)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.white.opacity(0.03))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.1), lineWidth: 1))
        )
        .padding(.horizontal)
    }
    
    /// Gradient circle + AsyncImage stack. Extracted into its own view so
    /// the PhotosPicker label can host the visual and the camera-overlay
    /// can sit on top via the parent's `.overlay(alignment:)`.
    private var avatarStack: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [.red, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 88, height: 88)
                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 4))
                .shadow(color: .red.opacity(0.3), radius: 10, x: 0, y: 5)

            if let urlString = avatarUrlString,
               !urlString.isEmpty {
                SignedAsyncImage(urlString: urlString) { phase in
                    switch phase {
                    case .empty:
                        Text(user?.name.prefix(1).uppercased() ?? "U")
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: 88, height: 88)
                            .clipShape(Circle())
                    case .failure:
                        Text(user?.name.prefix(1).uppercased() ?? "U")
                            .font(.system(size: 36, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                    @unknown default:
                        EmptyView()
                    }
                }
                .frame(width: 88, height: 88)
            } else {
                Text(user?.name.prefix(1).uppercased() ?? "U")
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundColor(.white)
            }
        }
    }

    /// Picker → compress → /upload/profile_photo → PATCH /auth/me with the
    /// returned URL → refreshMe so subsequent screens (side menu, top-bar
    /// chip) pick up the new value. Optimistic via `avatarOverride` so the
    /// avatar updates the instant the upload finishes.
    private func handlePick(item: PhotosPickerItem) async {
        defer { pickerItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            uploadError = "Couldn't read the selected image."
            return
        }
        uploading = true
        defer { uploading = false }
        // uploadImage talks to URLSession directly, so unlike every other call it
        // gets no silent 401 refresh-and-replay. A cheap authenticated GET first
        // lets an expired access token be refreshed before the upload goes out.
        await KinematicRepository.shared.refreshMe()
        // KinematicRepository routes to /upload/<type>. The profile photo lands
        // in the private avatars bucket; the stored URL is signed on display by
        // SignedAsyncImage (GET /media/sign), exactly like the CRM More avatar.
        guard let url = await KinematicRepository.shared.uploadImage(image: image, type: "profile_photo"),
              !url.isEmpty else {
            uploadError = "Upload failed. Try again on a stronger network."
            return
        }
        let ok = await KinematicRepository.shared.patchMyProfile(avatarUrl: url)
        if !ok {
            uploadError = "Photo uploaded but couldn't save to your profile. Try again."
            return
        }
        avatarOverride = url
        await KinematicRepository.shared.refreshMe()
        user = Session.currentUser
        notifyAvatarChanged()
    }

    /// PATCH avatar_url null → refreshMe, mirroring the upload path. The
    /// override is set to "" (not nil) so the initials show immediately even if
    /// the refresh below can't reach the server.
    private func removePhoto() async {
        uploading = true
        defer { uploading = false }
        guard await KinematicRepository.shared.clearMyAvatar() else {
            uploadError = "Couldn't remove your photo. Try again."
            return
        }
        avatarOverride = ""
        await KinematicRepository.shared.refreshMe()
        user = Session.currentUser
        notifyAvatarChanged()
    }

    /// `Session.currentUser` is plain UserDefaults — nothing observes it — so
    /// other screens that draw the avatar (the CRM More tab row) only pick up
    /// the change when something they observe publishes. Poke `KiniAppState`,
    /// which they do observe, so they re-read it.
    private func notifyAvatarChanged() {
        appState.objectWillChange.send()
    }

    private var weeklySummary: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("THIS WEEK SUMMARY")
                .font(.system(size: 12, weight: .black))
                .tracking(1)
                .foregroundColor(.gray)
                .padding(.horizontal)
            
            HStack(spacing: 12) {
                ProfileStatCard(title: "Forms", value: "\(appState.summary?.tffCount ?? 0)", color: .red)
                ProfileStatCard(title: "TFF", value: "0", color: .green)
                ProfileStatCard(title: "Days", value: "0", color: Brand.red)
            }
            .padding(.horizontal)
        }
    }
    
    private var accountDetails: some View {
        VStack(alignment: .leading, spacing: 1) {
            ProfileRow(icon: "envelope.fill", label: "Email", value: user?.email ?? "Not logged")
            ProfileRow(icon: "phone.fill", label: "Mobile", value: user?.mobile ?? "NA")
            ProfileRow(icon: "building.2.fill", label: "Organization", value: user?.orgName ?? "Kinematic Global")
        }
        .background(Color.white.opacity(0.03))
        .cornerRadius(20)
        .padding(.horizontal)
    }

    private var securityLinks: some View {
        NavigationLink(destination: ChangePasswordView()) {
            AccountLinkRow(icon: "key.fill",
                           title: "Change password",
                           subtitle: "Update the password you sign in with")
        }
        .buttonStyle(.plain)
        .padding(.bottom, 24)
    }
}

/// Tappable card row (icon · title · subtitle · chevron) used as the label of
/// the Account NavigationLinks on the Settings and Profile screens.
struct AccountLinkRow: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(Brand.red)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(Color(uiColor: .label))
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundColor(.gray).font(.caption)
        }
        .padding(16)
        .background(Color.white.opacity(0.03))
        .cornerRadius(20)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
    }
}

struct ProfileStatCard: View {
    let title: String
    let value: String
    let color: Color
    
    var body: some View {
        VStack(spacing: 8) {
            Text(value)
                .font(.system(size: 24, weight: .black))
                .foregroundColor(color)
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.white.opacity(0.03))
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.05), lineWidth: 1))
    }
}

struct ProfileRow: View {
    let icon: String; let label: String; let value: String
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .foregroundColor(Brand.red.opacity(0.8))
                .font(.system(size: 18))
                .frame(width: 30)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption2).foregroundColor(.gray)
                Text(value).font(.system(size: 15, weight: .medium)).foregroundColor(Color(uiColor: .label))
            }
            Spacer()
        }
        .padding(16)
    }
}

// ── NEW SETTINGS VIEW (Parity with Android) ─────────────────────

struct SettingsView: View {
    @ObservedObject var appState = KiniAppState.shared
    
    /// Is this Settings row shown to the signed-in client? (hide flag + the gate the row has always had.) Used to order the
    /// blocks: a hidden row never pulls its block up the screen.
    private func rowShown(_ id: String) -> Bool {
        switch id {
        case "face_enrollment": return ClientFeatures.hasFaceAttendance && ClientFeatures.settingsVisible("face_enrollment")
        case "rate_app":        return ClientFeatures.featureOn(RatePrompt.featureId) && ClientFeatures.settingsVisible("rate_app")
        default:                return ClientFeatures.settingsVisible(id)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Each Settings section is admin-manageable per client (App
                // Customization → Settings) and relabelable. Appearance / modules /
                // security / about can be hidden; Account + Sign Out are essential.
                // The blocks are drawn in the built-in order unless the admin arranged Settings in Client Management
                // (app_ui_config.layout.settings); Account keeps its place behind whatever is listed, Sign Out stays last.
                ForEach(SettingsLayout.blocks(listed: ClientFeatures.layoutOrder("settings"), isShown: rowShown), id: \.self) { block in
                    settingsBlock(block)
                }

                Spacer(minLength: 40)
                
                // Sign Out
                Button(action: { appState.logout() }) {
                    HStack {
                        Image(systemName: "arrow.right.square")
                        Text("Sign Out")
                    }
                    .font(.headline)
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.red.opacity(0.1))
                    .cornerRadius(16)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.red.opacity(0.3), lineWidth: 1))
                }
                .padding(.horizontal)
                .padding(.bottom, 40)
            }
            .padding(.top, 20)
        }
        .navigationTitle("Settings")
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }

    @ViewBuilder
    private func settingsBlock(_ block: String) -> some View {
        switch block {
        case "appearance": appearanceBlock
        case "modules":    modulesBlock
        case "security":   securityBlock
        case "account":    accountBlock
        case "rate_app":
            // Rate the app — opt-in per client (app_ui_config.features.rate_prompt) and hideable (settings.rate_app);
            // draws nothing for everyone else.
            RateThisAppRow()
        default:           aboutBlock
        }
    }

    // Appearance Section
    @ViewBuilder
    private var appearanceBlock: some View {
        if ClientFeatures.settingsVisible("appearance") {
        VStack(alignment: .leading, spacing: 16) {
            Text(ClientFeatures.labelFor("settings", "appearance", default: "APPEARANCE"))
                .font(.system(size: 12, weight: .black))
                .foregroundColor(.gray)
                .padding(.horizontal)

            VStack(alignment: .leading, spacing: 12) {
                Text("App Theme")
                    .font(.headline)
                    .foregroundColor(.white)
                Text("Choose how the app looks")
                    .font(.caption)
                    .foregroundColor(.gray)

                HStack(spacing: 10) {
                    ThemeToggleCard(title: "System", type: .system, current: appState.theme, icon: "circle.lefthalf.filled")
                    ThemeToggleCard(title: "Light", type: .light, current: appState.theme, icon: "sun.max.fill")
                    ThemeToggleCard(title: "Dark", type: .dark, current: appState.theme, icon: "moon.stars.fill")
                }
            }
            .padding(20)
            .background(Color.white.opacity(0.03))
            .cornerRadius(24)
            .padding(.horizontal)

            // Language — English, Hindi or Kannada. Applies at once and is remembered on this device.
            VStack(alignment: .leading, spacing: 12) {
                Text("Language")
                    .font(.headline)
                    .foregroundColor(.white)
                Text("Choose the language the app is shown in")
                    .font(.caption)
                    .foregroundColor(.gray)
                LanguagePicker()
            }
            .padding(20)
            .background(Color.white.opacity(0.03))
            .cornerRadius(24)
            .padding(.horizontal)
        }
        }
    }

    // MODULES — CRM-only toggle + Face Enrollment, each independently
    // manageable; the whole section hides when both are hidden. The two rows
    // follow the admin's order too (settings.crm_only_mode / settings.face_enrollment).
    private var moduleRows: [String] {
        let shown = ["crm_only_mode", "face_enrollment"].filter { rowShown($0) }
        return ClientFeatures.ordered(shown, section: "settings", id: { $0 })
    }

    @ViewBuilder
    private var modulesBlock: some View {
        if !moduleRows.isEmpty {
        VStack(alignment: .leading, spacing: 16) {
            Text("MODULES")
                .font(.system(size: 12, weight: .black))
                .foregroundColor(.gray)
                .padding(.horizontal)

            ForEach(moduleRows, id: \.self) { row in
                if row == "crm_only_mode" {
                    CRMOnlyToggleCard()
                        .padding(.horizontal)
                } else {
                    faceEnrollmentRow
                }
            }
        }
        }
    }

    // Face enrolment (module face_attendance) — supervised enroll /
    // re-enroll on top of the silent auto-enrol at first check-in.
    private var faceEnrollmentRow: some View {
        NavigationLink(destination: FaceEnrollmentView()) {
            HStack(spacing: 14) {
                Image(systemName: "faceid")
                    .font(.system(size: 20))
                    .foregroundColor(.red)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ClientFeatures.labelFor("settings", "face_enrollment", default: "Face Enrollment")).font(.headline).foregroundColor(.white)
                    Text("Register your face for attendance").font(.caption).foregroundColor(.gray)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundColor(.gray).font(.caption)
            }
            .padding(16)
            .background(Color.white.opacity(0.03))
            .cornerRadius(20)
            .padding(.horizontal)
        }
        .buttonStyle(.plain)
    }

    // Security
    @ViewBuilder
    private var securityBlock: some View {
        if ClientFeatures.settingsVisible("app_lock") {
        VStack(alignment: .leading, spacing: 16) {
            Text("SECURITY")
                .font(.system(size: 12, weight: .black))
                .foregroundColor(.gray)
                .padding(.horizontal)

            AppLockToggleCard()
                .padding(.horizontal)
        }
        }
    }

    // Account Summary
    private var accountBlock: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("ACCOUNT")
                .font(.system(size: 12, weight: .black))
                .foregroundColor(.gray)
                .padding(.horizontal)
            
            HStack(spacing: 16) {
                Circle()
                    .fill(Color.red.opacity(0.1))
                    .frame(width: 50, height: 50)
                    .overlay(Text(Session.currentUser?.name.prefix(1) ?? "U").foregroundColor(.red).bold())
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(Session.currentUser?.name ?? "User").font(.headline)
                    Text(Session.currentUser?.role ?? "Executive").font(.subheadline).foregroundColor(.gray)
                }
                Spacer()
            }
            .padding(16)
            .background(Color.white.opacity(0.03))
            .cornerRadius(20)
            .padding(.horizontal)

            // Profile photo + voluntary password change. Always present
            // (Account is one of the essential, non-hideable sections) so
            // every user can reach them whatever the side menu hides.
            NavigationLink(destination: ProfileView()) {
                AccountLinkRow(icon: "person.crop.circle.fill",
                               title: "Profile & photo",
                               subtitle: "Update your profile picture")
            }
            .buttonStyle(.plain)

            NavigationLink(destination: ChangePasswordView()) {
                AccountLinkRow(icon: "key.fill",
                               title: "Change password",
                               subtitle: "Update the password you sign in with")
            }
            .buttonStyle(.plain)
        }
    }

    // About section
    @ViewBuilder
    private var aboutBlock: some View {
        if ClientFeatures.settingsVisible("about") {
        VStack(alignment: .leading, spacing: 16) {
            Text(ClientFeatures.labelFor("settings", "about", default: "ABOUT"))
                .font(.system(size: 12, weight: .black))
                .foregroundColor(.gray)
                .padding(.horizontal)

            VStack(spacing: 0) {
                AboutRow(label: "App Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"))")
                Divider().background(Color.white.opacity(0.1))
                AboutRow(label: "Build Mode", value: "Production")
            }
            .background(Color.white.opacity(0.03))
            .cornerRadius(20)
            .padding(.horizontal)
        }
        }
    }
}

struct ThemeToggleCard: View {
    let title: String
    let type: AppTheme
    let current: AppTheme
    let icon: String
    
    var isSelected: Bool { type == current }
    
    var body: some View {
        Button(action: { KiniAppState.shared.theme = type }) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                Text(title)
                    .font(.system(size: 12, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(isSelected ? Color.red.opacity(0.1) : Color(uiColor: .label).opacity(0.03))
            .foregroundColor(isSelected ? .red : .gray)
            .cornerRadius(16)
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(isSelected ? Color.red.opacity(0.4) : Color.clear, lineWidth: 1)
            )
        }
    }
}

struct AboutRow: View {
    let label: String; let value: String
    var body: some View {
        HStack {
            Text(label).foregroundColor(.gray)
            Spacer()
            Text(value).foregroundColor(Color(uiColor: .secondaryLabel)).bold()
        }
        .font(.system(size: 14))
        .padding(16)
    }
}

struct CRMOnlyToggleCard: View {
    @AppStorage("crm_only_mode") private var crmOnlyMode: Bool = false

    var body: some View {
        Toggle(isOn: $crmOnlyMode) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.rectangle.stack.fill")
                    .foregroundColor(.red)
                    .frame(width: 28, height: 28)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text("CRM-only mode")
                        .font(.system(size: 14, weight: .bold))
                    Text("Hide attendance + route. Show only CRM screens.")
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
            }
        }
        .tint(.red)
        .padding(16)
        .background(Color.white.opacity(0.03))
        .cornerRadius(16)
    }
}

/// Toggle for the biometric App Lock. Persists to UserDefaults under
/// `app_lock_enabled` (same key `LockManager` reads). Default OFF. Turning it
/// on takes effect the next time the app is backgrounded / cold-launched — the
/// lock never fires mid-session while the user is actively using Settings.
struct AppLockToggleCard: View {
    // Literal key kept in lockstep with `LockManager.enabledDefaultsKey`.
    @AppStorage("app_lock_enabled") private var appLockEnabled: Bool = false

    var body: some View {
        Toggle(isOn: $appLockEnabled) {
            HStack(spacing: 12) {
                Image(systemName: "faceid")
                    .foregroundColor(.red)
                    .frame(width: 28, height: 28)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text("App Lock (Face ID / passcode)")
                        .font(.system(size: 14, weight: .bold))
                    Text("Require Face ID, Touch ID, or your passcode each time you open the app.")
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
            }
        }
        .tint(.red)
        .padding(16)
        .background(Color.white.opacity(0.03))
        .cornerRadius(16)
    }
}
