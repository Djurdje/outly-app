import SwiftUI

@MainActor
struct LoginView: View {
    @AppStorage("authStage") private var authStage: String = "login"
    @EnvironmentObject private var session: SessionStore
    @AppStorage("pendingEmail") private var pendingEmail: String = ""
    /// Enkratno obvestilo (npr. po ponastavitvi gesla). Pokaze se in pobrise.
    @AppStorage("loginNotice") private var loginNotice: String = ""

    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var isLoading = false
    private enum Polje { case email, geslo }
    @FocusState private var fokus: Polje?

    var body: some View {
        NavigationStack {
            loginContent
        }
        .preferredColorScheme(.dark)
    }

    private var loginContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Brez drsenja: AuthOkvir skrci logotip; ob tipkovnici skrije druzabne gumbe in jezik (rezerva: ScrollView).
            AuthOkvir { tipkovnica in
                VStack(spacing: tipkovnica ? 12 : 18) {
                    Button {
                        loginNotice = ""
                        authStage = "register"
                    } label: {
                        Text("Create an account")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(Color.outlyBlue)
                            .padding(.top, 6)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)

                    Text("Sign in with your email and password")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.top, -6)

                    VStack(spacing: 12) {
                        OutlyTextField(placeholder: "email@domain.com", text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .focused($fokus, equals: .email)
                            .submitLabel(.next)

                        OutlySecureField(placeholder: "password", text: $password)
                            .textContentType(.password)
                            .focused($fokus, equals: .geslo)
                            .submitLabel(.go)
                    }
                    .onSubmit {
                        // Return: e-naslov -> geslo; geslo -> isto dejanje kot gumb Continue (ne med nalaganjem).
                        if fokus == .email {
                            fokus = .geslo
                        } else if !isLoading {
                            Task { await login() }
                        }
                    }
                    .padding(.top, 6)

                    HStack {
                        Spacer()
                        NavigationLink {
                            ForgotPasswordView()
                        } label: {
                            Text("Forgot password?")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white.opacity(0.8))
                        }
                    }
                    .padding(.top, -6)

                    if let n = session.sessionExpiredNotice {
                        Text(n)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.orange)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    }

                    if !loginNotice.isEmpty {
                        Text(loginNotice)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.green)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    }

                    if let message = message {
                        Text(message)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    }

                    OutlyPrimaryButton(title: isLoading ? "Continue..." : "Continue", isLoading: isLoading) {
                        Task { await login() }
                    }
                    .disabled(isLoading)
                    .outlySij(moc: 0.5)

                    // Continue with Apple / Google (od 14. 11. 2026); stavek o pogojih je nad gumbi (DruzabniGumbi).
                    // Ob odprti tipkovnici skrito, a v drevesu (ohrani @State prijave z Applom/Googlom).
                    DruzabniGumbi()
                        .skrijBrezUnicenja(tipkovnica)
                }
            } noga: { tipkovnica in
                // Preklop jezika se pred prijavo.
                JezikGumb()
                    .padding(.top, 14)
                    .skrijBrezUnicenja(tipkovnica)
            }
        }
    }

    private func login() async {
        message = nil
        loginNotice = ""

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard cleanEmail.contains("@") else {
            message = String(localized: "Enter a valid email address.")
            return
        }
        guard !password.isEmpty else {
            message = String(localized: "Enter your password.")
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            // Prijava pri Supabase (edina identiteta). Backend Outlyja zeton preveri
            // in ob prvem klicu (GET /me) racun poveze ali ustvari.
            let seja = try await SupabaseAuth.shared.signIn(email: cleanEmail, password: password)

            session.setSession(token: seja.accessToken, refreshToken: seja.refreshToken)
            CakajocaPotrditev.shared.pocisti()
            guard session.isLoggedIn else {
                // Keychain je zavrnil zapis (redko; npr. naprava se ni odklenjena po zagonu).
                message = String(localized: "Could not save your session on this device. Please try again.")
                return
            }
            // GET /me naredi SessionLoadingView takoj po preklopu na "main".
            authStage = "main"

        } catch {
            let text = error.userMessage
            let nepotrjen = (error as? SupabaseAuthError)?.code == "email_not_confirmed"

            await MainActor.run {
                message = text
                // E-naslov se ni potrjen: na zaslon s kodo iz maila.
                if nepotrjen {
                    pendingEmail = cleanEmail
                    // Samo v pomnilniku (glej CakajocaPotrditev): isti tok kot po registraciji.
                    CakajocaPotrditev.shared.shrani(email: cleanEmail, geslo: password)
                    authStage = "verifyEmail"
                }
            }
        }
    }
}
