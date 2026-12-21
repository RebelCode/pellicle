import SwiftUI
import Upload

/// Upload settings: the person's own S3-compatible bucket and how links are made. The secret key goes
/// straight to the Keychain and is never shown again.
struct UploadPane: View {
    @Bindable private var settings = SettingsStore.shared
    @Bindable private var secret = UploadSecret.shared
    @State private var typedSecret = ""
    @State private var replacingSecret = false
    @State private var testing = false
    @State private var testResult: Result<String, UploadFailure>?

    private static let lifetimes: [(String, Int)] = [("1 hour", 3600), ("1 day", 86400), ("7 days", 7 * 86400)]

    var body: some View {
        Form {
            Section {
                TextField("Endpoint", text: $settings.uploadEndpoint, prompt: Text(verbatim: "https://s3.example.com"))
                TextField("Region", text: $settings.uploadRegion, prompt: Text(verbatim: "auto"))
                TextField("Bucket", text: $settings.uploadBucket, prompt: Text(verbatim: "screenshots"))
                Picker("Bucket address", selection: $settings.uploadAddressing) {
                    Text("In the path").tag(UploadDestination.Addressing.path)
                    Text("In the host name").tag(UploadDestination.Addressing.virtualHosted)
                }
                TextField("Access key ID", text: $settings.uploadAccessKeyID, prompt: Text("Required"))
                secretRow
            } header: {
                Text("Storage")
            } footer: {
                Text("Works with any storage that speaks the S3 API, such as Cloudflare R2, Amazon S3, Backblaze B2 or MinIO. The endpoint is the S3 API address your storage gives, without the bucket. Pellicle uploads straight to it; nothing passes through anyone else\u{2019}s server.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                TextField("Public address", text: $settings.uploadPublicURL, prompt: Text(verbatim: "https://files.example.com"))
                if settings.uploadPublicURL.trimmingCharacters(in: .whitespaces).isEmpty {
                    Picker(selection: $settings.uploadLinkLifetime) {
                        ForEach(Self.lifetimes, id: \.1) { Text($0.0).tag($0.1) }
                        if !Self.lifetimes.contains(where: { $0.1 == settings.uploadLinkLifetime }) {
                            Text(Duration.seconds(settings.uploadLinkLifetime).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide))).tag(settings.uploadLinkLifetime)
                        }
                    } label: {
                        Text("Private links work for")
                        Text("Without a public address, each link is signed and stops working after this long.")
                    }
                }
                TextField("Folder", text: $settings.uploadPrefix, prompt: Text("None"))
                Toggle(isOn: $settings.uploadRandomNames) {
                    Text("Random file names")
                    Text(settings.uploadRandomNames ? "Nobody can guess one link from another." : "Files keep their names, with a short random tag so nothing gets replaced.")
                }
            } header: {
                Text("Links")
            } footer: {
                Text("The public address is where anyone can open the bucket, such as a custom domain. Leave it empty for private links that stop working after a while.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                LabeledContent {
                    Button("Test Connection") { test() }
                        .disabled(testing || !UploadService.shared.isSetUp)
                } label: {
                    Text("Connection")
                    statusText
                }
            }
        }
        .paneStyle()
        .onAppear { secret.refresh() }
        .onChange(of: settings.uploadDestination) { testResult = nil }
    }

    @ViewBuilder private var secretRow: some View {
        if secret.isSaved && !replacingSecret {
            LabeledContent {
                HStack(spacing: 8) {
                    Button("Change\u{2026}") { replacingSecret = true }
                    Button("Remove") {
                        secret.remove()
                        testResult = nil
                    }
                }
            } label: {
                Text("Secret access key")
                Text("Saved in your Keychain.")
            }
        } else {
            LabeledContent {
                HStack(spacing: 8) {
                    SecureField("Secret access key", text: $typedSecret, prompt: Text("Paste it here"))
                        .labelsHidden()
                        .frame(width: 180)
                        .onSubmit(saveSecret)
                    Button("Save", action: saveSecret)
                        .disabled(typedSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } label: {
                Text("Secret access key")
                Text("Kept in your Keychain, never in settings or backups.")
            }
        }
    }

    @ViewBuilder private var statusText: some View {
        if testing {
            Text("Testing\u{2026}")
        } else if let testResult {
            switch testResult {
            case .success(let message): Text(message).foregroundStyle(.green)
            case .failure(let failure): Text(failure.message).foregroundStyle(.red)
            }
        } else if case .failure(let problem) = settings.uploadDestination.resolve(), !settings.uploadEndpoint.isEmpty || !settings.uploadBucket.isEmpty {
            Text(problem.message)
        } else if !secret.isSaved, !settings.uploadEndpoint.isEmpty {
            Text("Add the secret access key to finish.")
        } else if UploadService.shared.isSetUp {
            Text("Uploads a small file and removes it again.")
        } else {
            Text("Fill in your storage\u{2019}s details to start.")
        }
    }

    private func saveSecret() {
        guard secret.save(typedSecret) else { return }
        typedSecret = ""
        replacingSecret = false
        testResult = nil
    }

    private func test() {
        testing = true
        testResult = nil
        Task {
            testResult = await UploadService.shared.testConnection()
            testing = false
        }
    }
}
