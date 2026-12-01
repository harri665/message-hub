import SwiftUI

/// Sign in with the hub's address and its password, as in the desktop app.
struct LoginView: View {
    @Environment(AppModel.self) private var app
    @State private var server = Prefs.server
    @State private var password = ""
    @FocusState private var focus: Field?
    enum Field { case server, password }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                        Text("Message Hub").font(.title2.bold())
                        Text("iMessage, SMS and WhatsApp in one inbox, from your own hub.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("messages.example.com", text: $server)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .accessibilityIdentifier("server")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(signIn)
                        .accessibilityIdentifier("password")
                } header: {
                    Text("Hub address and password")
                } footer: {
                    Text("Each person uses their own hub's address, for example https://messages.example.com.")
                }
                Section {
                    Button(action: signIn) {
                        HStack {
                            Spacer()
                            if app.busy { ProgressView() } else { Text("Sign In").bold() }
                            Spacer()
                        }
                    }
                    .disabled(app.busy || server.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    .accessibilityIdentifier("signIn")
                }
            }
            .navigationTitle("Sign In")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { focus = server.isEmpty ? .server : .password }
        }
    }

    private func signIn() {
        guard !app.busy else { return }
        Task { await app.login(server: server, password: password) }
    }
}
