import SwiftUI

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            BrandMark().frame(width: 88, height: 88)
            Text("Foretop")
                .font(.system(.largeTitle, weight: .bold).width(.expanded))
                .padding(.top, 24)
            Text("Watch your Frigate cameras, review what happened and manage your server from your iPhone or iPad.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Spacer()
            Button { model.isAddingServer = true } label: {
                Text("Connect to Frigate").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .accessibilityIdentifier("connect")
            Text("You need a running Frigate server, version 0.16 or later. Foretop is an independent app and isn't affiliated with Frigate, Inc.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 16)
        }
        .padding(24)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }
}

struct TrustPrompt: View {
    let certificate: UntrustedCertificate
    let trust: () -> Void
    let cancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "lock.trianglebadge.exclamationmark").font(.largeTitle).foregroundStyle(Color.amber)
                Text("Do you trust this server?").font(.title2.weight(.semibold))
                Text("\(certificate.host) uses a certificate your iPhone doesn't recognise. That's normal for Frigate's built-in certificate on a home network. If you're somewhere else, someone could be impersonating your server.")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Certificate").font(.footnote).foregroundStyle(.secondary)
                    Text(certificate.summary)
                    Text("SHA-256 fingerprint").font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
                    Text(certificate.displayFingerprint).font(.footnote.monospaced()).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 16))
                Button { trust() } label: { Text("Trust This Certificate").frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent).controlSize(.large)
                Button { cancel() } label: { Text("Don't Trust").frame(maxWidth: .infinity) }
                    .buttonStyle(.glass).controlSize(.large)
            }
            .padding(24)
            .frame(maxWidth: 520)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }
}
