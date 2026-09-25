import SwiftUI
import PhotosUI

struct GroupsView: View {
    @Bindable var model: AppModel
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var showProfile = false
    @State private var pendingJoin: Bool?
    private var ready: Bool { model.social.userID != nil && model.social.profile != nil }
    var body: some View {
        List {
            Section {
                Button("Create a group", systemImage: "plus.circle.fill") { open(joining: false) }
                    .accessibilityIdentifier("createGroup")
                Button("Join with a code", systemImage: "ticket") { open(joining: true) }
            }.listRowBackground(StepStyle.surface)
            if !ready {
                Section {
                    Label("Walk together", systemImage: "person.3.fill").font(.headline)
                    Text("Create your profile, start a group, and share its invite code. Your weekly steps appear together here.")
                        .foregroundStyle(StepStyle.muted)
                    Button("Set up profile & picture") { pendingJoin = nil; showProfile = true }
                }.listRowBackground(StepStyle.surface)
            }
            ForEach(model.social.groups) { group in
                NavigationLink(value: group) {
                    HStack(spacing: 12) {
                        PeerAvatar(model: model, path: group.photo_path, name: group.name)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name).font(.headline)
                            Text("Weekly rankings · \(TimeZonePresentation.city(group.timezone))")
                                .font(.caption).foregroundStyle(StepStyle.muted)
                        }
                    }.padding(.vertical, 4)
                }.listRowBackground(StepStyle.surface)
            }
            if ready && model.social.groups.isEmpty { Text("Your first group starts here. Invite a friend to walk with you.") }
            if let error = model.social.error { Text(error).foregroundStyle(StepStyle.orange) }
        }.refreshable { await model.social.loadGroups() }
            .navigationTitle("Groups").stepSurface()
            .toolbar { Button("My profile", systemImage: "person.crop.circle") { pendingJoin = nil; showProfile = true } }
            .navigationDestination(for: WalkingGroup.self) { GroupDetailView(model: model, group: $0) }
            .sheet(isPresented: $showCreate) { GroupEntryView(model: model, joining: false) }
            .sheet(isPresented: $showJoin) { GroupEntryView(model: model, joining: true) }
            .sheet(isPresented: $showProfile, onDismiss: {
                if ready, let joining = pendingJoin { showJoin = joining; showCreate = !joining }
                pendingJoin = nil
            }) {
                NavigationStack {
                    ProfileView(model: model)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showProfile = false } } }
                }
            }
            .task { await model.social.loadGroups() }
    }
    private func open(joining: Bool) {
        if ready { showJoin = joining; showCreate = !joining }
        else { pendingJoin = joining; showProfile = true }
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
    @State private var created: UUID?
    @State private var invite: String?
    @State private var photoSelection: PhotosPickerItem?
    @State private var photo: Data?
    var body: some View {
        NavigationStack {
            Form {
                if let created {
                    Section("Ready to walk together") {
                        Text(text).font(.title2.bold())
                        AvatarView(data: photo, name: text)
                        PhotosPicker("Add group picture", selection: $photoSelection, matching: .images).disabled(busy)
                        if let invite {
                            Text(invite).font(.body.monospaced()).textSelection(.enabled)
                            ShareLink("Share invite code", item: invite)
                            Text("Anyone with this code can preview and join your private group. Expires in 7 days.").font(.caption)
                        } else {
                            Button("Get invite code") { run { guard let repository = model.social.groupRepository else { return }; invite = try await repository.invite(group: created) } }
                        }
                    }
                } else {
                TextField(joining ? "Invite code" : "Group name", text: $text).textInputAutocapitalization(joining ? .never : .words).autocorrectionDisabled()
                    .disabled(busy)
                    .onChange(of: text) { _, _ in preview = nil; consent = false }
                if joining {
                    Button("Preview invite") {
                        run {
                            guard let repository = model.social.groupRepository else { return }
                            let code = text, session = model.session
                            let result = try await repository.preview(code: code)
                            guard code == text, session == model.session else { return }
                            preview = result
                        }
                    }.disabled(text.isEmpty || busy)
                }
                if !joining || preview != nil {
                    Section("Sharing with this private group") {
                        Text(joining ? (preview?.name ?? "") : text).font(.headline)
                        Text("Days follow \(TimeZonePresentation.name(preview?.timezone ?? model.settings.timezone)). This stays fixed.")
                        Text("Supabase will store your profile name, photo, and eligible daily iPhone step totals. Current members can see them. Today's earlier steps are included, but nothing before your join date or group creation.")
                        Text("Leaving or being removed deletes this membership's shared steps and stops future access. An owner must delete the group before leaving. Your personal goal stays private.")
                        Toggle("I agree to share with this group", isOn: $consent)
                        Button(joining ? "Join group" : "Create group") {
                            run {
                                guard let repository = model.social.groupRepository else { return }
                                let owner = model.owner
                                if joining {
                                    try await repository.join(code: text)
                                    guard owner == model.owner else { return }
                                    await model.social.loadGroups(); dismiss()
                                } else {
                                    let id = try await repository.create(name: text)
                                    guard owner == model.owner else { return }
                                    created = id
                                    await model.social.loadGroups()
                                    let code = try await repository.invite(group: id)
                                    guard owner == model.owner else { return }
                                    invite = code
                                }
                            }
                        }.disabled(!consent || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                    }
                }
                }
                if let error { Text(error).foregroundStyle(.red) }
                if busy { ProgressView() }
            }.navigationTitle(joining ? "Join a group" : "New group").stepSurface().toolbar { Button(created == nil ? "Cancel" : "Done") { dismiss() } }
                .onChange(of: photoSelection) { _, item in
                    guard let item, let created, let repository = model.social.groupRepository else { return }
                    let owner = model.owner
                    run {
                        guard let raw = try await item.loadTransferable(type: Data.self), owner == model.owner else { throw CancellationError() }
                        let prepared = try AvatarProcessor.prepare(raw)
                        try await repository.uploadPhoto(group: created, raw: prepared)
                        guard owner == model.owner else { return }
                        photo = prepared; await model.social.loadGroups()
                    }
                }
        }
    }
    func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil
        let session = model.session
        Task {
            defer { busy = false }
            guard session == model.session else { return }
            do { try await operation() }
            catch { if session == model.session { self.error = error.localizedDescription } }
        }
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
    @State private var photoSelection: PhotosPickerItem?
    @State private var busy = false
    var currentGroup: WalkingGroup { model.social.groups.first { $0.id == group.id } ?? group }
    var isOwner: Bool { model.social.userID == group.owner_id }
    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    PeerAvatar(model: model, path: currentGroup.photo_path, name: currentGroup.name)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(currentGroup.name).font(.title2.bold())
                        Text("This week · \(TimeZonePresentation.city(group.timezone))").font(.caption).foregroundStyle(StepStyle.muted)
                    }
                }
                if isOwner {
                    PhotosPicker("Choose group picture", selection: $photoSelection, matching: .images).disabled(busy)
                    if currentGroup.photo_path != nil { Button("Remove group picture") { run { try await model.social.groupRepository?.removePhoto(group: group.id); await model.social.loadGroups() } } }
                    Button("Get an invite code", systemImage: "person.badge.plus") { run { invite = try await model.social.groupRepository?.invite(group: group.id) } }
                    if let invite { ShareLink("Share invite code", item: invite); Text(invite).font(.caption.monospaced()).textSelection(.enabled) }
                }
            }.listRowBackground(StepStyle.surface)
            LeaderboardView(model: model, group: group)
            Section("Members") {
                ForEach(members) { member in
                    HStack {
                        PeerAvatar(model: model, path: member.avatar_path, name: member.display_name)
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
                    Button("Revoke invite") { run { try await model.social.groupRepository?.action("revoke_invite", group: group.id); invite = nil } }
                    Button("Delete group", role: .destructive) { confirming = "Delete this group, all memberships, and its shared steps?"; showConfirmation = true }
                }
            } else { Button("Leave group", role: .destructive) { confirming = "Leave this group and delete your shared steps?"; showConfirmation = true } }
            if let error { Text(error).foregroundStyle(.red) }
        }.navigationTitle(currentGroup.name).navigationBarTitleDisplayMode(.inline).stepSurface()
            .onChange(of: photoSelection) { _, item in
                guard let item, let repository = model.social.groupRepository else { return }
                let owner = model.owner
                run {
                    guard let raw = try await item.loadTransferable(type: Data.self), owner == model.owner else { throw CancellationError() }
                    try await repository.uploadPhoto(group: group.id, raw: raw)
                    guard owner == model.owner else { return }
                    await model.social.loadGroups()
                }
            }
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
        guard let repository = model.social.groupRepository else { return }
        let session = model.session
        do {
            let result = try await repository.members(group: group.id)
            guard session == model.session, !Task.isCancelled else { return }
            members = result; error = nil
        } catch {
            guard session == model.session, !Task.isCancelled else { return }
            members = []; self.error = error.localizedDescription
        }
    }
    func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        let session = model.session
        Task {
            defer { busy = false }
            guard session == model.session else { return }
            do { try await operation(); if session == model.session { error = nil } }
            catch { if session == model.session { self.error = error.localizedDescription } }
        }
    }
}
