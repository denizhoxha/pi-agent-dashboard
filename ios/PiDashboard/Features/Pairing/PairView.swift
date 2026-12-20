import SwiftUI

struct PairView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pairing = PairingService()
    @State private var code = ""
    @State private var name = PairingService.defaultDeviceName
    @State private var showScanner = false

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "pi")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.tint)
                    Text("Connect to your pi-dashboard")
                        .font(.title2.bold())
                    Text("On the desktop dashboard open **Settings ▸ Gateway ▸ Connect a device**. Scan the QR code, or paste the pairing link.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }

            switch pairing.phase {
            case .idle, .failed:
                Section("Pairing code") {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan QR code", systemImage: "qrcode.viewfinder")
                    }
                    TextField("https://…/pair#…  or  pi:pair:v1.…", text: $code, axis: .vertical)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                        .lineLimit(1...4)
                    Button("Paste from clipboard") {
                        if let s = UIPasteboard.general.string { code = s }
                    }
                }
                Section("This device") {
                    TextField("Device name", text: $name)
                }
                if case .failed(let msg) = pairing.phase {
                    Section { Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
                }
                Section {
                    Button("Pair") { pairing.start(payloadText: code, label: name) }
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                        .frame(maxWidth: .infinity)
                        .bold()
                }
            case .verifying:
                Section {
                    HStack { ProgressView(); Text("Verifying server identity…").padding(.leading, 8) }
                }
            case .waitingForApproval(let confirm):
                Section("Approve on the dashboard") {
                    Text("Type this code into the approval dialog on your desktop dashboard:")
                        .font(.callout)
                    Text(Self.group(confirm))
                        .font(.system(size: 40, weight: .semibold, design: .monospaced))
                        .frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                        .padding(.vertical, 8)
                    HStack { ProgressView(); Text("Waiting for approval…").foregroundStyle(.secondary) }
                    Button("Cancel", role: .cancel) { pairing.cancel() }
                }
            case .done(let profile):
                Section {
                    Label("Paired with \(profile.label)", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                }
            }
        }
        .navigationTitle("Pair")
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

    static func group(_ code: String) -> String {
        guard code.count == 8 else { return code }
        return String(code.prefix(4)) + " " + String(code.suffix(4))
    }
}
