import SwiftUI

struct PairView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pairing = PairingService()
    @State private var code = ""
    @State private var name = PairingService.defaultDeviceName
    @State private var showScanner = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                hero
                switch pairing.phase {
                case .idle, .failed:
                    entry
                case .verifying:
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Verifying server identity…")
                        Spacer()
                    }
                    .padding(16)
                    .card()
                case .waitingForApproval(let confirm):
                    approval(confirm)
                case .done(let profile):
                    Label("Paired with \(profile.displayName)", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Theme.ok)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Pair")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(app.servers.isEmpty ? .hidden : .automatic, for: .navigationBar)
        .sheet(isPresented: $showScanner) {
            QRScannerSheet { value in
                showScanner = false
                code = value
                pairing.start(payloadText: value, label: name)
            }
        }
        .onChange(of: pairing.phase) { _, phase in
            if case .done(let profile) = phase {
                app.reloadServers(select: profile.id)
                dismiss()
            }
        }
        .onOpenURL { url in
            code = url.absoluteString
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("π")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 60, height: 60)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                .accessibilityHidden(true)
            Text("PiGo Mobile")
                .font(.system(size: 30, weight: .bold))
            Text("Connect to your pi-dashboard")
                .font(.title3.weight(.semibold))
            Text("On your computer, open **Settings ▸ Gateway ▸ Connect a device**, then scan the QR code or paste the pairing link.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
            Link(destination: Links.pairingGuide) {
                Label("How to pair, step by step", systemImage: "questionmark.circle")
                    .font(.callout.weight(.medium))
            }
            .accessibilityIdentifier("pairing-guide")
        }
        .padding(.top, 12)
    }

    @ViewBuilder private var entry: some View {
        Button {
            showScanner = true
        } label: {
            Label("Scan QR code", systemImage: "qrcode.viewfinder")
        }
        .buttonStyle(PrimaryButtonStyle())

        VStack(alignment: .leading, spacing: 10) {
            Text("Or paste the pairing link").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            TextField("https://…/pair#…  or  pi:pair:v1.…", text: $code, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.footnote.monospaced())
                .lineLimit(1...4)
                .accessibilityLabel("Pairing link")
            HStack {
                PasteButton(payloadType: String.self) { strings in
                    if let s = strings.first { code = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
                Spacer()
                if !code.isEmpty {
                    Button("Clear") { code = "" }.font(.footnote).tint(.secondary)
                }
            }
        }
        .padding(16)
        .card()

        VStack(alignment: .leading, spacing: 10) {
            Text("This device").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            TextField("Device name", text: $name)
        }
        .padding(16)
        .card()

        if case .failed(let msg) = pairing.phase {
            NoticeRow(notice: Notice(id: "pair-error", kind: .error, text: msg))
        }

        Button("Pair") { pairing.start(payloadText: code, label: name) }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)

        VStack(alignment: .leading, spacing: 10) {
            Text("No pi-dashboard yet?").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            Link(destination: Links.desktopLatest) {
                Label("Get pi-dashboard for your computer", systemImage: "arrow.down.circle")
                    .font(.callout)
            }
            Button {
                app.startDemo()
            } label: {
                Label("Try the demo", systemImage: "play.circle")
                    .font(.callout)
            }
        }
        .tint(Theme.accent)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func approval(_ confirm: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Approve on the dashboard").font(.headline)
            Text("Type this code into the approval dialog on your computer.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(Self.group(confirm))
                .font(.system(size: 42, weight: .semibold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Theme.sunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .textSelection(.enabled)
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for approval…").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { pairing.cancel() }.tint(Theme.accent)
            }
        }
        .padding(16)
        .card()
    }

    static func group(_ code: String) -> String {
        guard code.count == 8 else { return code }
        return String(code.prefix(4)) + " " + String(code.suffix(4))
    }
}
