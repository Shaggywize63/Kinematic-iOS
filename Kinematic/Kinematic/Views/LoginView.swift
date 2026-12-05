import SwiftUI

// MARK: - Theme-aware tokens

private struct LoginTheme {
    let isDark: Bool
    var background: Color  { isDark ? Brand.navy  : Brand.paper }
    var surface:    Color  { isDark ? Color.white.opacity(0.04) : Brand.stone }
    var border:     Color  { isDark ? Color.white.opacity(0.10) : Brand.rule }
    var text:       Color  { isDark ? Brand.paper : Brand.ink }
    var textDim:    Color  { isDark ? Color.white.opacity(0.65) : Color.black.opacity(0.55) }
    var textMuted:  Color  { isDark ? Color.white.opacity(0.45) : Color.black.opacity(0.40) }
    var placeholder:Color  { isDark ? Color.white.opacity(0.35) : Color.black.opacity(0.30) }
    var fieldText:  Color  { isDark ? Brand.paper : Brand.ink }
}

struct VibrantBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        ZStack {
            (isDark ? Brand.navy : Brand.paper).ignoresSafeArea()

            // Rasterized into a single offscreen layer via .drawingGroup
            // so the 70–100pt blurs are computed once on the GPU instead
            // of being recomputed every time an ancestor's body re-runs
            // (e.g. on each keystroke inside LoginView's TextField).
            ZStack {
                Circle()
                    .fill(Brand.red.opacity(isDark ? 0.10 : 0.05))
                    .frame(width: 500, height: 500)
                    .offset(x: -180, y: -300)
                    .blur(radius: 80)

                Circle()
                    .fill(Brand.red.opacity(isDark ? 0.06 : 0.03))
                    .frame(width: 400, height: 400)
                    .offset(x: 180, y: 350)
                    .blur(radius: 70)

                Circle()
                    .fill(Brand.info.opacity(isDark ? 0.05 : 0.03))
                    .frame(width: 300, height: 300)
                    .blur(radius: 100)
            }
            .drawingGroup(opaque: false, colorMode: .nonLinear)
            .allowsHitTesting(false)
        }
        .allowsHitTesting(false)
    }
}

private struct BrandFieldChrome: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        let theme = LoginTheme(isDark: colorScheme == .dark)
        content
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            )
    }
}

private extension View {
    func brandFieldChrome() -> some View { modifier(BrandFieldChrome()) }
}

struct LoginView: View {
    let onSuccess: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    // Sheet-presented forgot-password flow. Reusing a sheet rather than
    // a NavigationLink keeps LoginView free of NavigationStack and means
    // any cold-start deep link (kinematic://reset-password?...) handled
    // by KinematicApp can also flip this sheet open.
    @State private var showForgotPassword = false
    /// True while either credential field has focus, i.e. the keyboard is up. Drives the collapsed
    /// spacer and the scroll-to-button below.
    @State private var editing = false
    /// Scroll anchor on the Sign in button, so focusing a field brings the button into view.
    fileprivate static let submitAnchor = "login-submit"

    var body: some View {
        let theme = LoginTheme(isDark: colorScheme == .dark)
        // VibrantBackgroundView is mounted once at ContentView root, so we
        // don't re-mount it here. The email/password state lives in
        // `CredentialsForm` (a child view) rather than here, so a keystroke
        // only re-renders that small subtree — the custom-font header, labels
        // and footer below are NOT rebuilt on every character, which is what
        // made typing feel laggy.
        ZStack {
          ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {

                    Spacer().frame(height: 36)

                    // Brand lockup — mark on top, then the wordmark + signature
                    // line grouped tightly beneath it. Matches the splash and
                    // keeps the header compact (no big top gap).
                    VStack(alignment: .leading, spacing: 14) {
                        KinematicBrandMark(size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Kinematic")
                                .font(Brand.Display.extraBold(30))
                                .tracking(-0.4)
                                .foregroundColor(theme.text)
                            Text("Motion, made measurable.")
                                .font(Brand.Display.medium(14))
                                .foregroundColor(theme.textMuted)
                        }
                    }
                    .padding(.bottom, 32)

                    Text("Welcome back")
                        .font(Brand.Display.bold(30))
                        .tracking(-0.3)
                        .foregroundColor(theme.text)
                        .padding(.bottom, 12)

                    Text("Sign in to your Kinematic account.")
                        .font(Brand.Body.regular(15))
                        .foregroundColor(theme.textDim)
                        .padding(.bottom, 48)

                    // `onEditingChanged` fires only when focus moves between the fields, never per
                    // keystroke, so keeping the form a separate view still means typing does not rebuild
                    // this header and footer.
                    CredentialsForm(theme: theme, onSuccess: onSuccess) { editing = $0 }

                    // Forgot-password kicks off the self-service flow —
                    // opens ForgotPasswordSheet which collects the email,
                    // posts /auth/forgot-password, and shows the
                    // "check your inbox" confirmation.
                    HStack(spacing: 4) {
                        Text("Forgot your password?")
                            .font(Brand.Body.regular(12))
                            .foregroundColor(theme.textMuted)
                        Button {
                            showForgotPassword = true
                        } label: {
                            Text("Reset it")
                                .font(Brand.Body.regular(12).weight(.semibold))
                                .foregroundColor(Brand.red)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 20)

                    // 80pt of air reads nicely at rest, but with the keyboard up it buries the Sign in
                    // button under the footer. Collapse it while a field is focused.
                    Spacer().frame(height: editing ? 12 : 80)

                    VStack(spacing: 8) {
                        Text("KINEMATIC v1.0")
                            .font(Brand.Mono.bold(10))
                            .tracking(2)
                            .foregroundColor(theme.textMuted)

                        Text("Role-based access controlled by your administrator.")
                            .font(Brand.Body.regular(11))
                            .foregroundColor(theme.textMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 32)
                }
            }
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            // NO `.ignoresSafeArea(.keyboard)` here. That was the bug: it told SwiftUI not to inset the
            // scroll view for the keyboard, so the Sign in button stayed underneath it with no way to
            // reach it. Letting the safe area shrink is what makes the button scrollable into view.
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: editing) { _, nowEditing in
                guard nowEditing else { return }
                // One hop after the keyboard's inset lands, or the scroll is computed against the old
                // height and stops short of the button.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(Self.submitAnchor, anchor: .bottom)
                    }
                }
            }
          }
        }
        .sheet(isPresented: $showForgotPassword) {
            ForgotPasswordView()
        }
    }
}

/// Email + password fields, error, and the sign-in button. Owns the text
/// state so a keystroke only re-renders this subtree, not the whole login
/// screen (custom-font header/footer above stay untouched → no typing lag).
private struct CredentialsForm: View {
    let theme: LoginTheme
    let onSuccess: () -> Void
    /// Called when focus enters or leaves the fields — the parent uses it to make room for the keyboard.
    let onEditingChanged: (Bool) -> Void

    private enum Field { case email, password }
    @FocusState private var focus: Field?

    @State private var email = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage = ""
    @State private var showPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("EMAIL")
                .font(Brand.Mono.bold(Brand.Scale.eyebrow))
                .tracking(0.8)
                .foregroundColor(theme.textMuted)
                .padding(.bottom, 10)

            HStack(spacing: 12) {
                Image(systemName: "envelope")
                    .foregroundColor(Brand.red)
                    .font(.system(size: 15, weight: .medium))
                TextField(
                    "",
                    text: $email,
                    prompt: Text("you@company.com").foregroundColor(theme.placeholder)
                )
                .foregroundColor(theme.fieldText)
                .font(Brand.Body.medium(15))
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textContentType(.username)
                .focused($focus, equals: .email)
                .submitLabel(.next)
                .onSubmit { focus = .password }
            }
            .brandFieldChrome()
            .padding(.bottom, 24)

            Text("PASSWORD")
                .font(Brand.Mono.bold(Brand.Scale.eyebrow))
                .tracking(0.8)
                .foregroundColor(theme.textMuted)
                .padding(.bottom, 10)

            HStack(spacing: 12) {
                Image(systemName: "lock")
                    .foregroundColor(Brand.red)
                    .font(.system(size: 15, weight: .medium))
                if showPassword {
                    TextField(
                        "",
                        text: $password,
                        prompt: Text("Enter your password").foregroundColor(theme.placeholder)
                    )
                    .foregroundColor(theme.fieldText)
                    .font(Brand.Body.medium(15))
                    .textFieldStyle(.plain)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submitIfReady)
                } else {
                    SecureField(
                        "",
                        text: $password,
                        prompt: Text("Enter your password").foregroundColor(theme.placeholder)
                    )
                    .foregroundColor(theme.fieldText)
                    .font(Brand.Body.medium(15))
                    .textFieldStyle(.plain)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submitIfReady)
                }
                Button(action: { showPassword.toggle() }) {
                    Image(systemName: showPassword ? "eye.slash" : "eye")
                        .foregroundColor(theme.textMuted)
                        .font(.system(size: 14, weight: .medium))
                }
            }
            .brandFieldChrome()

            if !errorMessage.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundColor(Brand.red)
                        .font(.system(size: 14))
                    Text(errorMessage)
                        .font(Brand.Body.medium(13))
                        .foregroundColor(Brand.red)
                }
                .padding(.top, 12)
            }

            Button(action: performLogin) {
                HStack(spacing: 10) {
                    if isLoading {
                        ProgressView().tint(Brand.paper)
                    } else {
                        Text("Sign in")
                            .font(Brand.Display.semiBold(16))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .foregroundColor(Brand.paper)
                .background(Brand.red)
                .cornerRadius(14)
                .shadow(color: Brand.red.opacity(0.30), radius: 18, y: 8)
            }
            .disabled(isLoading || email.isEmpty || password.isEmpty)
            .opacity((isLoading || email.isEmpty || password.isEmpty) ? 0.7 : 1.0)
            .padding(.top, 28)
            .id(LoginView.submitAnchor)
        }
        .onChange(of: focus) { _, now in onEditingChanged(now != nil) }
    }

    /// Return on the password field signs in — but only when the button itself would be enabled, so a
    /// half-filled form does not fire a request that is bound to fail.
    private func submitIfReady() {
        guard !isLoading, !email.isEmpty, !password.isEmpty else { return }
        focus = nil
        performLogin()
    }

    private func performLogin() {
        isLoading = true
        errorMessage = ""
        Task {
            let phone = email.allSatisfy({ $0.isNumber }) ? email : nil
            let em = phone == nil ? email : ""
            let (success, error) = await KinematicRepository.shared.login(email: em, phone: phone, pass: password)
            await MainActor.run {
                isLoading = false
                if success {
                    onSuccess()
                } else {
                    errorMessage = error ?? "Sign in failed. Check your credentials."
                }
            }
        }
    }
}
