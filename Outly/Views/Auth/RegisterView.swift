import SwiftUI

struct RegisterView: View {
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var isLoading = false
    @State private var message: String?
    /// Barva sporocila: true = uspeh (zeleno). Message je zdaj lokaliziran, zato barve
    /// ne moremo vec ugotoviti iz besed v besedilu (kot prej).
    @State private var messageIsSuccess = false
    private enum Polje { case uporabnik, email, geslo, potrditev }
    @FocusState private var fokus: Polje?

    /// Drugo polje je neprazno, gesli pa se ne ujemata: sporocilo pod poljem sproti.
    private var gesliSeNeujemata: Bool { !confirmPassword.isEmpty && password != confirmPassword }

    @AppStorage("authStage") private var authStage: String = "register"
    @AppStorage("pendingEmail") private var pendingEmail: String = ""   // ✅ DODANO

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Brez drsenja: AuthOkvir skrci logotip; ob tipkovnici skrije druzabne gumbe (rezerva: ScrollView).
            AuthOkvir { tipkovnica in
                VStack(spacing: tipkovnica ? 10 : 18) {
                    Text("Create an account")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(Color.outlyBlue)
                        .padding(.top, 6)

                    VStack(spacing: tipkovnica ? 8 : 12) {
                        OutlyTextField(placeholder: "username", text: $username)
                            .textContentType(.nickname)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .focused($fokus, equals: .uporabnik)
                            .submitLabel(.next)

                        OutlyTextField(placeholder: "email@domain.com", text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .focused($fokus, equals: .email)
                            .submitLabel(.next)

                        OutlySecureField(placeholder: "password", text: $password)
                            .textContentType(.newPassword)
                            .focused($fokus, equals: .geslo)
                            .submitLabel(.next)
                        OutlySecureField(placeholder: "confirm password", text: $confirmPassword)
                            .textContentType(.newPassword)
                            .focused($fokus, equals: .potrditev)
                            .submitLabel(.go)

                        if gesliSeNeujemata {
                            Text("Passwords do not match.")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }
                    }
                    .onSubmit {
                        // Return: naslednje polje; na zadnjem isto dejanje kot gumb Sign up (ne med nalaganjem).
                        switch fokus {
                        case .uporabnik: fokus = .email
                        case .email: fokus = .geslo
                        case .geslo: fokus = .potrditev
                        case .potrditev, .none:
                            if !isLoading { Task { await register() } }
                        }
                    }
                    .padding(.top, tipkovnica ? 0 : 10)

                    // Sporocilo "Passwords do not match." je ze pod poljem; ne podvajaj.
                    if let message = message, !(gesliSeNeujemata && message == String(localized: "Passwords do not match.")) {
                        Text(message)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(messageIsSuccess ? .green : .red)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                            .padding(.horizontal, 18)
                    }

                    HStack(spacing: 14) {
                        OutlyPrimaryButton(title: isLoading ? "Signing up..." : "Sign up", isLoading: isLoading) {
                            Task { await register() }
                        }
                        .disabled(isLoading)
                        .outlySij(moc: 0.5)

                        Button {
                            authStage = "login"
                        } label: {
                            Text("Sign in")
                                .font(.system(size: 16, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.white)
                                .foregroundColor(Color.black.opacity(0.65))
                                .cornerRadius(14)
                        }
                        .disabled(isLoading)
                    }
                    .padding(.top, tipkovnica ? 0 : 8)

                    // Continue with Apple / Google: isti gumbi kot na prijavi (racun nastane ob prvi prijavi); stavek o pogojih je nad njima.
                    // Ob odprti tipkovnici skrito, a v drevesu (ohrani @State prijave z Applom/Googlom).
                    DruzabniGumbi()
                        .skrijBrezUnicenja(tipkovnica)
                }
            } noga: { _ in
                Color.clear.frame(height: 0)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: password) { _, _ in pocistiZastarelNeujemanje() }
        .onChange(of: confirmPassword) { _, _ in pocistiZastarelNeujemanje() }
    }

    /// Po popravku gesla ne ostane staro sporocilo o neujemanju iz `register()`.
    private func pocistiZastarelNeujemanje() {
        if message == String(localized: "Passwords do not match.") { message = nil }
    }

    func register() async {
        message = nil

        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard trimmedUsername.count >= 3 else {
            message = String(localized: "Username must be at least 3 characters.")
            return
        }
        guard trimmedUsername.count <= 20 else {
            message = String(localized: "Username can have at most 20 characters.")
            return
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        guard trimmedUsername.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            message = String(localized: "Username can contain only letters, numbers and underscore.")
            return
        }

        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard cleanEmail.contains("@") else {
            message = String(localized: "Enter a valid email address.")
            return
        }
        guard password.count >= 8 else {
            message = String(localized: "Password must be at least 8 characters.")
            return
        }
        guard password == confirmPassword else {
            message = String(localized: "Passwords do not match.")
            return
        }

        messageIsSuccess = false
        isLoading = true
        defer { isLoading = false }

        // Registracija pri Supabase (edina identiteta). Username gre v user_metadata;
        // backend ga prevzame, ko ob prvi prijavi ustvari lokalni racun.
        do {
            let ustvarjen = try await SupabaseAuth.shared.signUp(
                email: cleanEmail, password: password, username: trimmedUsername
            )
            await MainActor.run {
                if ustvarjen {
                    pendingEmail = cleanEmail
                    // Samo v pomnilniku: ce uporabnik potrdi e-naslov s povezavo v mailu, ga VerifyEmailView
                    // ob vrnitvi tiho prijavi (koda je takrat ze porabljena).
                    CakajocaPotrditev.shared.shrani(email: cleanEmail, geslo: password)
                    messageIsSuccess = true
                    message = String(localized: "Account created. Check your email for the code.")
                    authStage = "verifyEmail"
                } else {
                    message = String(localized: "That email is already registered. Sign in instead.")
                }
            }
        } catch {
            await MainActor.run {
                message = error.userMessage
            }
        }
    }
}
