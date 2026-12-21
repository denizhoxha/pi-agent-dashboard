import SwiftUI

/// The web dashboard's "Add Folder": browse the server's disk, pick folders, optionally
/// file them in a workspace and trust them for pi. Pinned folders show in the list
/// even with nothing running, so a session can be started there.
struct AddFolderView: View {
    let store: DashboardStore
    @Environment(\.dismiss) private var dismiss
    @State private var listing: DashboardStore.BrowseResult?
    @State private var error: String?
    @State private var loading = false
    @State private var query = ""
    @State private var picked: Set<String> = []
    @State private var workspaceId: String?
    @State private var trust = false
    @State private var newWorkspace = false
    @State private var workspaceName = ""

    var body: some View {
        List {
            if let listing {
                Section {
                    if let parent = listing.parent {
                        Button { open(parent) } label: { Label("Up to \((parent as NSString).lastPathComponent)", systemImage: "arrow.up") }
                    }
                    ForEach(listing.entries) { e in
                        HStack(spacing: 10) {
                            Button { toggle(e.path) } label: {
                                Image(systemName: picked.contains(e.path) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked.contains(e.path) ? Theme.accent : .secondary)
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(picked.contains(e.path) ? "Deselect \(e.name)" : "Select \(e.name)")
                            Button { open(e.path) } label: {
                                HStack {
                                    Image(systemName: "folder").foregroundStyle(.secondary)
                                    Text(e.name).foregroundStyle(Theme.ink)
                                    if e.isGit { Chip(icon: "arrow.triangle.branch", text: "git") }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())   // the whole row opens the folder
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if listing.entries.isEmpty { Text("No folders here").foregroundStyle(.secondary) }
                } header: {
                    Text(listing.current).textCase(nil).lineLimit(2).truncationMode(.head)
                }
                Section {
                    Picker("Workspace", selection: $workspaceId) {
                        Text("None").tag(String?.none)
                        ForEach(store.workspaces) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Button("New workspace…", systemImage: "plus") { newWorkspace = true }
                    Toggle("Trust this folder", isOn: $trust)
                } footer: {
                    Text("Trusted folders let pi load the project's own extensions and settings.")
                }
            } else if let error {
                ContentUnavailableView("Can't browse", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            }
        }
        .searchable(text: $query, prompt: "Filter folders")
        .onSubmit(of: .search) { reload() }
        .onChange(of: query) { _, q in if q.isEmpty { reload() } }
        .navigationTitle("Add folder")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(addTitle) {
                    store.addFolders(targets, workspaceId: workspaceId, trust: trust)
                    dismiss()
                }
                .disabled(targets.isEmpty)
            }
        }
        .alert("New workspace", isPresented: $newWorkspace) {
            TextField("Name", text: $workspaceName)
            Button("Create") {
                let name = workspaceName.trimmingCharacters(in: .whitespacesAndNewlines)
                store.createWorkspace(name)
                workspaceName = ""
                pendingWorkspaceName = name
            }
            Button("Cancel", role: .cancel) {}
        }
        // Pick the workspace we just created once the server echoes it.
        .onChange(of: store.workspaces) { _, list in
            if let name = pendingWorkspaceName, let w = list.last(where: { $0.name == name }) {
                workspaceId = w.id
                pendingWorkspaceName = nil
            }
        }
        .task { reload(nil) }
    }

    @State private var pendingWorkspaceName: String?

    /// Selected folders, or the folder being browsed when none is ticked (never the home folder).
    private var targets: [String] {
        if !picked.isEmpty { return picked.sorted() }
        guard let l = listing, l.parent != nil else { return [] }
        return [l.current]
    }

    private var addTitle: String {
        if picked.count > 1 { return "Add \(picked.count)" }
        if picked.isEmpty, let l = listing, l.parent != nil { return "Add “\((l.current as NSString).lastPathComponent)”" }
        return "Add"
    }

    private func toggle(_ path: String) {
        if picked.contains(path) { picked.remove(path) } else { picked.insert(path) }
    }

    private func open(_ path: String) {
        query = ""
        reload(path)
    }

    private func reload(_ path: String? = nil) {
        let target = path ?? listing?.current
        loading = true
        Task {
            do {
                listing = try await store.browse(target, query: query)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
    }
}
