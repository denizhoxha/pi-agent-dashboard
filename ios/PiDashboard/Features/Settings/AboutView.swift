import SwiftUI

/// Credits: PiGo Mobile is a companion to the open-source pi-dashboard project.
enum Links {
    static let dashboardHome = URL(string: "https://pi-dashboard.dev")!
    static let desktopLatest = URL(string: "https://github.com/BlackBeltTechnology/pi-agent-dashboard/releases/latest")!
    static let dashboardSource = URL(string: "https://github.com/BlackBeltTechnology/pi-agent-dashboard")!
    static let appSource = URL(string: "https://github.com/denizhoxha/pi-agent-dashboard/tree/main/ios")!
    static let privacy = URL(string: "https://github.com/denizhoxha/pi-agent-dashboard/blob/main/ios/AppStore/PRIVACY.md")!
    static let support = URL(string: "https://github.com/denizhoxha/pi-agent-dashboard/issues")!
    /// Step-by-step pairing guide with screenshots of both sides.
    static let pairingGuide = URL(string: "https://github.com/denizhoxha/pi-agent-dashboard/blob/main/ios/docs/PAIRING.md")!
}

struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"
        return "\(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PiGo Mobile").font(.title2.bold())
                    Text("A mobile companion for **pi-dashboard**, the open-source dashboard for pi coding-agent sessions. PiGo Mobile needs a pi-dashboard running on your computer or server; it connects to it securely and lets you follow and steer your agents from anywhere.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                LabeledContent("Version", value: version)
            }
            Section {
                Link(destination: Links.desktopLatest) {
                    Label("Get the latest pi-dashboard for desktop", systemImage: "arrow.down.circle")
                }
                Link(destination: Links.dashboardHome) { Label("pi-dashboard.dev", systemImage: "globe") }
            } header: {
                Text("pi-dashboard")
            } footer: {
                Text("Built on pi-dashboard by BlackBelt Technology and its contributors. PiGo Mobile would not work without it.")
            }
            Section("Open source") {
                Link(destination: Links.dashboardSource) { Label("pi-dashboard source", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: Links.appSource) { Label("PiGo Mobile source", systemImage: "chevron.left.forwardslash.chevron.right") }
                Text("pi-dashboard is MIT-licensed, © 2026 Robert Csakany. PiGo Mobile is released under the same license.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Help") {
                Link(destination: Links.support) { Label("Report a problem", systemImage: "exclamationmark.bubble") }
                Link(destination: Links.privacy) { Label("Privacy policy", systemImage: "hand.raised") }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
