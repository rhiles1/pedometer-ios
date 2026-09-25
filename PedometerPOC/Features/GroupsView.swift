import SwiftUI

struct GroupsView: View {
    @Bindable var model: AppModel
    @State private var showCreate = false
    @State private var showJoin = false
    var body: some View {
        Group {
            if model.social.userID == nil || model.social.profile == nil {
                ContentUnavailableView("Walk together, privately", systemImage: "person.3", description: Text("Sign in and save your profile in the Profile tab to create or join a group. Personal tracking always works without an account."))
            } else {
                List {
                    Section {
                        Button("Create a private group", systemImage: "plus.circle") { showCreate = true }
                        Button("Join with an invite code", systemImage: "ticket") { showJoin = true }
                    }
                    ForEach(model.social.groups) { group in
                        NavigationLink(value: group) {
                            VStack(alignment: .leading) {
                                Text(group.name).font(.headline)
                                Text(group.timezone).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if model.social.groups.isEmpty { Text("No groups yet. Invite someone to walk with you.") }
                    if let error = model.social.error { Text(error).foregroundStyle(.red) }
                    Text("Rankings compare raw steps. Every goal is personal; groups have no shared targets.").font(.footnote)
                }.refreshable { await model.social.loadGroups() }
            }
        }.navigationTitle("Groups").stepSurface()
            .navigationDestination(for: WalkingGroup.self) { GroupDetailView(model: model, group: $0) }
            .sheet(isPresented: $showCreate) { GroupEntryView(model: model, joining: false) }
            .sheet(isPresented: $showJoin) { GroupEntryView(model: model, joining: true) }
            .task { await model.social.loadGroups() }
    }
}

struct GroupEntryView: View {
    @Bindable var model: AppModel
    let joining: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var consent = false
    @State private var preview: InvitePreview?
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                TextField(joining ? "Invite code" : "Group name", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: text) { _, _ in preview = nil; consent = false }
                if joining { Button("Preview invite") { run { preview = try await model.social.groupRepository?.preview(code: text) } }.disabled(text.isEmpty || busy) }
                if !joining || preview != nil {
                    Section("Sharing with this private group") {
                        Text(joining ? (preview?.name ?? "") : text).font(.headline)
                        Text("Timezone: \(preview?.timezone ?? model.settings.timezone). This stays fixed.")
                        Text("Supabase will store your profile name, photo, and eligible daily iPhone step totals. Current members can see them. Today's earlier steps are included, but nothing before your join date or group creation.")
                        Text("Leaving or being removed deletes this membership's shared steps and stops future access. An owner must delete the group before leaving. Your personal goal stays private.")
                        Toggle("I agree to share with this group", isOn: $consent)
                        Button(joining ? "Join group" : "Create group") {
                            run {
                                guard let repository = model.social.groupRepository else { return }
                                if joining { try await repository.join(code: text) } else { _ = try await repository.create(name: text) }
                                await model.social.loadGroups(); dismiss()
                            }
                        }.disabled(!consent || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
                if busy { ProgressView() }
            }.navigationTitle(joining ? "Join a group" : "New group").stepSurface().toolbar { Button("Cancel") { dismiss() } }
        }
    }
    func run(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true; error = nil
        Task { defer { busy = false }; do { try await operation() } catch { self.error = error.localizedDescription } }
    }
}

struct GroupDetailView: View {
    @Bindable var model: AppModel
    let group: WalkingGroup
    @Environment(\.dismiss) private var dismiss
    @State private var members: [GroupMember] = []
    @State private var invite: String?
    @State private var renamed = ""
    @State private var error: String?
    @State private var confirming: String?
    @State private var removeMember: GroupMember?
    @State private var showConfirmation = false
    var isOwner: Bool { model.social.userID == group.owner_id }
    var body: some View {
        List {
            Section { Text(group.timezone); Text("Eligible from \(group.eligible_from). Same-day steps can count.").font(.caption) }
            LeaderboardView(model: model, group: group)
            Section("Members") {
                ForEach(members) { member in
                    HStack {
                        Text(member.display_name)
                        Spacer()
                        if member.role == "owner" { Text("Owner").font(.caption) }
                        if isOwner && member.role != "owner" {
                            Button("Remove", role: .destructive) { removeMember = member; confirming = "Remove \(member.display_name) and delete their shared steps?"; showConfirmation = true }
                        }
                    }
                }
            }
            if isOwner {
                Section("Owner controls") {
                    TextField("Group name", text: $renamed)
                    Button("Rename") { run { try await model.social.groupRepository?.action("rename_group", group: group.id, extra: ["p_name": renamed]); await model.social.loadGroups() } }
                    Button("Create / rotate 7-day invite") { run { invite = try await model.social.groupRepository?.invite(group: group.id) } }
                    if let invite { ShareLink("Share invite code", item: invite); Text(invite).font(.caption.monospaced()).textSelection(.enabled) }
                    Button("Revoke invite") { run { try await model.social.groupRepository?.action("revoke_invite", group: group.id); invite = nil } }
                    Button("Delete group", role: .destructive) { confirming = "Delete this group, all memberships, and its shared steps?"; showConfirmation = true }
                }
            } else { Button("Leave group", role: .destructive) { confirming = "Leave this group and delete your shared steps?"; showConfirmation = true } }
            if let error { Text(error).foregroundStyle(.red) }
        }.navigationTitle(group.name).stepSurface()
            .task { renamed = group.name; await refresh() }
            .refreshable { await refresh() }
            .confirmationDialog(confirming ?? "Confirm", isPresented: $showConfirmation, titleVisibility: .visible) {
                Button("Confirm", role: .destructive) {
                    run {
                        if let member = removeMember {
                            try await model.social.groupRepository?.action("remove_member", group: group.id, extra: ["p_member_id": member.id.uuidString])
                            removeMember = nil; await refresh()
                        } else {
                            try await model.social.groupRepository?.action(isOwner ? "delete_group" : "leave_group", group: group.id)
                            await model.social.loadGroups(); dismiss()
                        }
                    }
                }
                Button("Cancel", role: .cancel) { removeMember = nil }
            }
    }
    func refresh() async {
        do { members = try await model.social.groupRepository?.members(group: group.id) ?? []; error = nil }
        catch { members = []; self.error = error.localizedDescription }
    }
    func run(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { do { try await operation(); error = nil } catch { self.error = error.localizedDescription } }
    }
}
