import SwiftUI
import UniformTypeIdentifiers

/// Adds or edits a server. Nothing is saved until a connection test succeeds or the user insists.
struct ServerEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private let id: UUID
    private let isNew: Bool
    @State private var address: String
    @State private var localAddress: String
    @State private var name: String
    @State private var username: String
    @State private var pins: Set<String>
    @State private var secrets: ServerSecrets
    @State private var isImporting = false
    @State private var pendingCertificate: Data?
    @State private var certificatePassword = ""
    @State private var problem: String?
    @State private var canSaveAnyway = false
    @State private var untrusted: UntrustedCertificate?
    @State private var isTesting = false
    @State private var confirmsRemoval = false

    init(profile: ServerProfile? = nil) {
        id = profile?.id ?? UUID()
        isNew = profile == nil
        _address = State(initialValue: profile?.url.absoluteString ?? "")
        _localAddress = State(initialValue: profile?.localURL?.absoluteString ?? "")
        _name = State(initialValue: profile?.name ?? "")
        _username = State(initialValue: profile?.username ?? "")
        _pins = State(initialValue: profile?.pinnedCertificates ?? [])
        _secrets = State(initialValue: profile.map { ProfileStore.secrets(for: $0.id) } ?? ServerSecrets())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Address", text: $address, prompt: Text(verbatim: "https://frigate.example.com"))
                        .textContentType(.URL).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Address").accessibilityIdentifier("address")
                    TextField("Name (optional)", text: $name)
                } header: { Text("Server") } footer: {
                    Text("Frigate usually listens on port 8971.")
                }

                Section {
                    TextField("Username", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("username")
                    SecureField("Password", text: $secrets.password)
                        .textContentType(.password).accessibilityIdentifier("password")
                } header: { Text("Frigate login") } footer: {
                    Text("Leave empty if your proxy signs you in, or if login is turned off in Frigate.")
                }

                headerSection
                certificateSection

                Section {
                    TextField("Address", text: $localAddress, prompt: Text(verbatim: "http://192.168.1.10:8971"))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Home network address")
                } header: { Text("Home network address") } footer: {
                    Text("Optional. Foretop tries this first and uses the main address when you're away. Your headers and certificate are sent here too.")
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.port)
                            .accessibilityIdentifier("problem")
                        if canSaveAnyway { Button("Save Anyway") { save() } }
                    }
                }

                if !isNew {
                    Section { Button("Remove Server", role: .destructive) { confirmsRemoval = true } }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(isNew ? "Add Server" : "Edit Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isTesting { ProgressView() } else {
                        Button(isNew ? "Connect" : "Save") { Task { await test() } }
                            .disabled(ServerProfile.normalizedURL(from: address) == nil)
                            .accessibilityIdentifier("save")
                    }
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pkcs12, UTType(filenameExtension: "pfx") ?? .pkcs12, .data]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                certificatePassword = ""
                pendingCertificate = try? Data(contentsOf: url)
            }
            .alert("Certificate password", isPresented: Binding { pendingCertificate != nil } set: { if !$0 { pendingCertificate = nil } }) {
                SecureField("Password", text: $certificatePassword)
                Button("Import") { importCertificate() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Enter the password that was set when this file was exported.") }
            .confirmationDialog("Remove this server?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                Button("Remove Server", role: .destructive) {
                    if let profile = model.servers.first(where: { $0.id == id }) { model.remove(profile) }
                    dismiss()
                }
            } message: { Text("This removes its login, headers and certificate from this device. Nothing changes on the server.") }
            .sheet(item: Binding { untrusted.map(Prompt.init) } set: { untrusted = $0?.certificate }) { prompt in
                TrustPrompt(certificate: prompt.certificate) {
                    pins.insert(prompt.certificate.fingerprint)
                    untrusted = nil
                    Task { await test() }
                } cancel: { untrusted = nil }
                .presentationDetents([.large])
            }
        }
        .showsToasts(inSheet: true)
        .interactiveDismissDisabled(isTesting)
    }

    private struct Prompt: Identifiable {
        let certificate: UntrustedCertificate
        var id: String { certificate.fingerprint }
    }

    private var headerSection: some View {
        Section {
            ForEach($secrets.headers) { $header in
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Header name", text: $header.name)
                        .font(.subheadline.weight(.medium))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("header-name")
                    SecureField("Value", text: $header.value)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("header-value")
                    if !header.name.isEmpty, !header.isValid {
                        Text("Header names can't contain spaces or special characters.").font(.footnote).foregroundStyle(Color.port)
                    }
                }
            }
            .onDelete { secrets.headers.remove(atOffsets: $0) }
            RowMenu("Add Header", systemImage: "plus") {
                Button("Custom Header") { add([""]) }
                Button("Cloudflare Access") { add(["CF-Access-Client-Id", "CF-Access-Client-Secret"]) }
                Button("Pangolin Access Token") { add(["P-Access-Token-Id", "P-Access-Token"]) }
                Button("Authorization") { add(["Authorization"]) }
            }
            .accessibilityIdentifier("add-header")
        } header: { Text("Custom headers") } footer: {
            Text("Sent with every request before the Frigate login, for access proxies such as Cloudflare Access, Authelia or Pangolin.")
        }
    }

    private var certificateSection: some View {
        Section {
            if let certificate = secrets.certificate {
                LabeledContent {
                    if let expires = certificate.expires {
                        Text(expires < .now ? "Expired" : "Until \(expires.formatted(date: .abbreviated, time: .omitted))")
                            .foregroundStyle(expires < .now ? Color.port : .secondary)
                    }
                } label: { Label(certificate.commonName, systemImage: "checkmark.seal.fill") }
                Button("Remove Certificate", role: .destructive) { secrets.certificate = nil }
            } else {
                Button("Import Certificate", systemImage: "doc.badge.plus") { isImporting = true }
                    .accessibilityIdentifier("import-certificate")
            }
        } header: { Text("Client certificate (mTLS)") } footer: {
            Text("For servers that identify devices by certificate. Import a .p12 or .pfx file. It's stored in this device's Keychain.")
        }
    }

    private func add(_ names: [String]) { secrets.headers += names.map { CustomHeader(name: $0, value: "") } }

    private func importCertificate() {
        guard let data = pendingCertificate else { return }
        do {
            secrets.certificate = try ClientIdentity.certificate(from: data, password: certificatePassword)
            problem = nil
        } catch {
            problem = error.localizedDescription
            canSaveAnyway = false
        }
        pendingCertificate = nil
    }

    private var profile: ServerProfile? {
        guard let url = ServerProfile.normalizedURL(from: address) else { return nil }
        let title = name.trimmingCharacters(in: .whitespaces)
        return ServerProfile(id: id, name: title.isEmpty ? url.host() ?? "Frigate" : title, url: url,
                             localURL: ServerProfile.normalizedURL(from: localAddress),
                             username: username.trimmingCharacters(in: .whitespaces), pinnedCertificates: pins)
    }

    private func test() async {
        guard let profile else { return }
        secrets.headers.removeAll { $0.name.isEmpty && $0.value.isEmpty }
        isTesting = true
        defer { isTesting = false }
        problem = nil
        do {
            try await APIClient(profile: profile, secrets: secrets).connect()
            save()
        } catch APIError.untrusted(let certificate) {
            untrusted = certificate
        } catch {
            problem = error.localizedDescription
            canSaveAnyway = true
        }
    }

    private func save() {
        guard let profile else { return }
        model.save(profile, secrets: secrets)
        dismiss()
    }
}
