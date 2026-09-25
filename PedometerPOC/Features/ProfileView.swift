import SwiftUI
import AuthenticationServices
import PhotosUI

struct ProfileView: View {
    @Bindable var model: AppModel
    @State private var cloudConsent = false
    @State private var associateGuest = false
    @State private var name = ""
    @State private var selection: PhotosPickerItem?
    @State private var showSignOut = false
    @State private var showGoal = false
    @State private var showReplacement = false
    @State private var showDeletion = false
    var social: SocialModel { model.social }
    var body: some View {
        Form {
            Section("Personal settings") {
                LabeledContent("Daily goal", value: model.settings.goal.formatted())
                LabeledContent("Home timezone", value: model.settings.timezone)
                Button("Edit goal") { showGoal = true }
            }
            if let message = social.configurationMessage { Section("Cloud setup") { Text(message) } }
            else if social.userID == nil {
                Section("An account is optional") {
                    Text("Personal steps and history work offline. Sign in only when you want a cloud profile or private walking groups.")
                    Toggle("I agree to store my profile and private settings with Supabase", isOn: $cloudConsent)
                    Toggle("Move this phone's guest history into my account", isOn: $associateGuest)
                    Text("Moving history explicitly associates these saved measurements with your account. Group sharing requires a separate confirmation.").font(.footnote)
                    SignInWithAppleButton(.signIn, onRequest: { social.prepareApple($0) }, onCompletion: { result in
                        run {
                            let authorization = try result.get()
                            let id = try await social.signIn(authorization)
                            try await model.switchOwner(id.uuidString.lowercased(), associateGuest: associateGuest)
                            try await social.loadProfile()
                            name = social.profile?.display_name ?? ""
                        }
                    }).frame(height: 46).disabled(!cloudConsent || social.busy)
                }
            } else {
                Section("Shared profile") {
                    HStack(spacing: 16) {
                        AvatarView(data: social.avatar, name: social.profile?.display_name ?? name)
                        Text(social.profile?.display_name ?? "Set up your profile").font(.headline)
                    }
                    TextField("Display name", text: $name).textContentType(.nickname)
                    Toggle("Store profile and private settings with Supabase", isOn: $cloudConsent)
                    Button("Save profile") { run { try await social.saveProfile(name: name, settings: model.settings, consent: cloudConsent); if let profile = social.profile { try Outbox(context: model.repository.context).cache(profile, owner: model.owner, kind: "profile") } } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !cloudConsent)
                    if social.profile != nil {
                        PhotosPicker("Choose profile picture", selection: $selection, matching: .images)
                        if social.profile?.avatar_path != nil { Button("Remove picture") { run { try await social.removeAvatar() } } }
                    }
                    Text("Your name and chosen photo are visible only to you and current group peers. Your goal, email, and full history are not shared with peers.").font(.footnote)
                    Button("Refresh profile") { run { try await social.loadProfile() } }
                }
                Section("Primary iPhone") {
                    Text(model.sync.status)
                    Text("Only one phone uploads. Replacing it revokes the old phone immediately. This phone starts at the next midnight in each group timezone; transition data can be incomplete.").font(.footnote)
                    Button("Use this iPhone as primary") { showReplacement = true }
                }
                Section("Account") {
                    Button("Sign out", role: .destructive) { showSignOut = true }
                    Button("Delete account", role: .destructive) { showDeletion = true }
                    Text("Saved account history stays isolated on this phone after sign-out. Guest tracking resumes separately.").font(.footnote)
                }
            }
            if social.busy { ProgressView("Working…") }
            if let error = social.error { Section("Cloud status") { Text(error).foregroundStyle(.red) } }
            Section("Privacy") {
                Text("iPhone only. No Watch, HealthKit, GPS, advertising, or AI. Only group-eligible summaries are uploaded after consent. Open the app regularly to preserve history and update your groups.")
                Text("Group summaries are retained for 30 days. Leaving removes that membership's shared steps. Profile photos cannot be recalled from someone who already downloaded them.")
            }
        }.navigationTitle("Profile").stepSurface()
            .sheet(isPresented: $showGoal) { GoalEditor(model: model) }
            .sheet(isPresented: $showDeletion) { DeleteAccountView(model: model) }
            .confirmationDialog("Sign out? Your private account history stays on this phone and is hidden from other accounts.", isPresented: $showSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { run { try await model.signOut() } }
            }
            .confirmationDialog("Replace the primary iPhone? The old phone stops uploading immediately, and this phone begins next midnight in each group's timezone.", isPresented: $showReplacement, titleVisibility: .visible) {
                Button("Replace primary iPhone", role: .destructive) { run { _ = try await model.sync.register(model: model, replace: true); await model.sync.perform(model: model, force: true) } }
            }
            .onAppear { name = social.profile?.display_name ?? ""; cloudConsent = social.profile != nil }
            .onChange(of: selection) { _, item in
                guard let item else { return }
                run {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw SensorFailure(message: "The selected image could not be read.") }
                    try await social.uploadAvatar(data)
                }
            }
    }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !social.busy else { return }
        social.busy = true; social.error = nil
        Task { defer { social.busy = false }; do { try await operation() } catch { social.error = error.localizedDescription } }
    }
}

struct AvatarView: View {
    let data: Data?
    let name: String
    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill() }
            else { Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()).font(.title2.bold()).frame(maxWidth: .infinity, maxHeight: .infinity).background(StepStyle.green.opacity(0.15)) }
        }.frame(width: 60, height: 60).clipShape(Circle()).accessibilityLabel("Profile picture for \(name)")
    }
}
