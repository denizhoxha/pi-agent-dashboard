import SwiftUI

/// Processes the agent left running in this session, with a way to stop them.
struct ProcessesView: View {
    let processes: [AgentProcess]
    let onKill: (AgentProcess) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirm: AgentProcess?

    var body: some View {
        NavigationStack {
            Group {
                if processes.isEmpty {
                    ContentUnavailableView("No running processes", systemImage: "gearshape.2",
                                           description: Text("Dev servers and background jobs the agent starts show up here."))
                } else {
                    List(processes) { p in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "gearshape.2").foregroundStyle(Theme.working).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 4) {
                                if let label = p.label, !label.isEmpty, label != p.command {
                                    Text(label).font(.subheadline.weight(.semibold))
                                }
                                Text(p.command)
                                    .font(.system(.footnote, design: .monospaced))
                                    .lineLimit(3)
                                    .textSelection(.enabled)
                                Text("PID \(p.pid) · running \(Self.elapsed(p.elapsedMs))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Button("Stop", role: .destructive) { confirm = p }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .listRowBackground(Theme.surface)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Processes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Stop this process?", isPresented: Binding(get: { confirm != nil },
                                                                           set: { if !$0 { confirm = nil } }),
                                titleVisibility: .visible) {
                Button("Stop process", role: .destructive) { if let p = confirm { onKill(p) } }
            } message: {
                Text(confirm?.command ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func elapsed(_ ms: Double) -> String {
        let s = Int(ms / 1000)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        return "\(s / 3600)h \(s % 3600 / 60)m"
    }
}
