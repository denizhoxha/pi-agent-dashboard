import SwiftUI

/// iPhone: stack (list → chat). iPad: sidebar + detail, side by side.
struct MainView: View {
    @Bindable var store: DashboardStore
    @State private var selection: String?
    /// Last open session, restored after relaunch (survives force-quit, unlike scene storage).
    @AppStorage("selectedSession") private var savedSelection: String?
    @State private var showSettings = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        NavigationSplitView {
            SessionListView(store: store, selection: $selection, showSettings: $showSettings)
        } detail: {
            if selection == DashboardStore.startingSelection {
                StartingSessionPage(store: store) { selection = nil }
            } else if let id = selection, store.sessions[id] != nil {
                ChatView(store: store, sessionId: id)
                    .id(id)
            } else {
                ContentUnavailableView("Pick a session",
                                       systemImage: "bubble.left.and.text.bubble.right",
                                       description: Text("\(store.liveCount) live · \(store.sessions.count) total"))
                    .background(Theme.background.ignoresSafeArea())
            }
        }
        .tint(Theme.accent)
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-PiOpen"), i + 1 < args.count { selection = args[i + 1]; return }
            #endif
            if selection == nil, horizontalSizeClass == .regular { selection = savedSelection }
        }
        .onChange(of: selection) { _, id in if id != DashboardStore.startingSelection { savedSelection = id } }
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { store.dismissToast() }
                    .task(id: toast.id) {
                        // Errors stay until tapped (they often need reading); notices fade.
                        guard !toast.isError else { return }
                        try? await Task.sleep(for: .seconds(4))
                        if store.toast == toast { store.dismissToast() }
                    }
            }
        }
        .animation(.snappy(duration: 0.25), value: store.toast)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView(store: store) }
        }
    }
}

struct ToastView: View {
    let toast: DashboardStore.Toast

    var body: some View {
        Label(toast.text, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(toast.isError ? Theme.danger : Theme.ink)
            .lineLimit(toast.isError ? 8 : 3)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .card(radius: 16)
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }
}

/// Opened straight away by "New session here": shows pi starting, then the list's
/// spawnedSessionId hand-off swaps in the real session; on failure, why and Try again.
struct StartingSessionPage: View {
    let store: DashboardStore
    let onClose: () -> Void

    private var folder: String { ((store.spawningCwd ?? store.spawnFailure?.cwd ?? store.lastSpawnCwd ?? "") as NSString).lastPathComponent }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if let setup = store.projectSetup {
                ProjectSetupView(store: store, setup: setup, folder: folder, onClose: onClose)
            } else if let failure = store.spawnFailure, store.spawningCwd == nil {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(Theme.danger)
                Text("Couldn't start the session").font(.title3.weight(.semibold))
                Text(failure.message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if failure.timedOutAfterMs != nil {
                    Text("Projects that set themselves up on first start (installing packages, building) can take "
                         + "longer than the dashboard waits. Trying again usually gets further each time.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                VStack(spacing: 10) {
                    if store.canAllowMoreStartTime {
                        Button {
                            Task { await store.retryWithMoreTime() }
                        } label: {
                            Text("Try again with more time (2 min)").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("retry-more-time")
                    }
                    HStack(spacing: 12) {
                        Button("Back", action: onClose).buttonStyle(.bordered)
                        Button("Try again") { store.retrySpawn() }
                            .buttonStyle(store.canAllowMoreStartTime ? AnyPrimitiveButtonStyle(.bordered) : AnyPrimitiveButtonStyle(.borderedProminent))
                    }
                }
                .tint(Theme.accent)
                .padding(.top, 6)
            } else {
                ProgressView().controlSize(.large)
                Text("Starting new session…").font(.title3.weight(.semibold))
                if !folder.isEmpty {
                    Text("pi is starting in **\(folder)** on your computer.\nThis page becomes the session as soon as it's ready.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if let since = store.spawnStartedAt {
                    Text(since, style: .timer).font(.footnote.monospacedDigit()).foregroundStyle(Theme.working)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("New session")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("starting-page")
        .onAppear { store.startingPageVisible = true }
        .onDisappear { store.startingPageVisible = false }
    }
}

/// The folder's first-run setup on the starting page: allow it, watch it, or get past a failure.
struct ProjectSetupView: View {
    let store: DashboardStore
    let setup: ProjectSetup
    let folder: String
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            switch setup.phase {
            case .checking:
                ProgressView().controlSize(.large)
                Text("Starting new session…").font(.title3.weight(.semibold))
                Text("Checking whether **\(folder)** needs setting up first.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            case .needsApproval(let command, _):
                Image(systemName: "hammer.fill").font(.system(size: 30)).foregroundStyle(Theme.accent)
                Text("Set up \(folder) first?").font(.title3.weight(.semibold))
                Text("This project runs a setup script before its first session. The dashboard will run it "
                     + "on your computer and remember that you allowed it.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                OutputBox(lines: [command]).accessibilityIdentifier("setup-command")
                VStack(spacing: 10) {
                    Button { store.approveSetup() } label: { Text("Allow and run setup").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("setup-allow")
                    HStack(spacing: 12) {
                        Button("Back") { store.cancelSetup(); onClose() }.buttonStyle(.bordered)
                        Button("Start without setup") { store.startWithoutSetup() }.buttonStyle(.bordered)
                            .accessibilityIdentifier("setup-skip")
                    }
                }
                .tint(Theme.accent)
            case .running:
                ProgressView().controlSize(.large)
                Text("Setting up \(folder)…").font(.title3.weight(.semibold))
                Text("Installing what the project needs. This runs once; the session starts right after.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text(setup.startedAt, style: .timer).font(.footnote.monospacedDigit()).foregroundStyle(Theme.working)
                if !setup.output.isEmpty { OutputBox(lines: setup.output).accessibilityIdentifier("setup-output") }
                Button("Start now without waiting") { store.startWithoutSetup() }
                    .font(.footnote).tint(Theme.accent)
            case .failed(let message, _):
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(Theme.danger)
                Text("Project setup failed").font(.title3.weight(.semibold))
                Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if !setup.output.isEmpty { OutputBox(lines: setup.output).accessibilityIdentifier("setup-output") }
                Text("The session often starts fine anyway, for example when only a last optional step broke. "
                     + "If you start anyway, the app does that for this folder from now on.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(spacing: 10) {
                    Button { store.startWithoutSetup() } label: { Text("Start session anyway").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("setup-start-anyway")
                    HStack(spacing: 12) {
                        Button("Back") { store.cancelSetup(); onClose() }.buttonStyle(.bordered)
                        Button("Try setup again") { store.retrySetup() }.buttonStyle(.bordered)
                    }
                }
                .tint(Theme.accent)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("project-setup")
    }
}

/// A few lines of command output, newest at the bottom.
private struct OutputBox: View {
    let lines: [String]

    var body: some View {
        Text(lines.joined(separator: "\n"))
            .font(.caption.monospaced())
            .foregroundStyle(Theme.ink.opacity(0.85))
            .lineLimit(10)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 520, alignment: .leading)
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .textSelection(.enabled)
    }
}

/// Lets a view pick a built-in button style at run time.
struct AnyPrimitiveButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
