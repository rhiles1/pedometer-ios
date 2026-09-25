import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    @State private var showGoal = false
    var body: some View {
        List {
            Section("Daily activity") {
                Button { showGoal = true } label: {
                    SettingsRow(icon: "scope", title: "Daily goal", detail: "\(model.settings.goal.formatted()) steps")
                        .overlay(alignment: .trailing) { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(StepStyle.muted) }
                }.accessibilityLabel("Daily goal").accessibilityValue("\(model.settings.goal) steps")
                NavigationLink { HomeTimeZoneView(model: model) } label: {
                    SettingsRow(icon: "globe.americas", title: "Home time zone", detail: TimeZonePresentation.city(model.settings.timezone))
                }.accessibilityIdentifier("homeTimezone")
            }.listRowBackground(StepStyle.surface)
            Section("Account") {
                NavigationLink { ProfileView(model: model) } label: {
                    SettingsRow(icon: "person.crop.circle", title: "Profile & account", detail: model.social.profile?.display_name ?? "Your profile and private groups")
                }
            }.listRowBackground(StepStyle.surface)
            Section("About") {
                NavigationLink { PrivacySettingsView() } label: {
                    SettingsRow(icon: "hand.raised", title: "Privacy & data", detail: "You're in control of what you share")
                }
            }.listRowBackground(StepStyle.surface)
            Section {
                Text("Your goals are personal. Groups compare steps, never goal percentages.")
                    .font(.footnote).foregroundStyle(StepStyle.muted)
                    .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
            }.listRowBackground(Color.clear)
        }
        .navigationTitle("Settings").stepSurface()
        .sheet(isPresented: $showGoal) { GoalEditor(model: model) }
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: String
    let detail: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium)).foregroundStyle(StepStyle.green)
                .frame(width: 42, height: 42).background(StepStyle.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail).font(.subheadline).foregroundStyle(StepStyle.muted)
            }.padding(.trailing, 12)
            Spacer(minLength: 0)
        }.padding(.vertical, 7)
    }
}

enum TimeZonePresentation {
    static func city(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }
    static func name(_ identifier: String) -> String {
        TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: .current) ?? city(identifier)
    }
    static func offset(_ identifier: String) -> String {
        let seconds = TimeZone(identifier: identifier)?.secondsFromGMT(for: Date()) ?? 0
        let minutes = abs(seconds) / 60
        return String(format: "GMT%@%02d:%02d", seconds < 0 ? "−" : "+", minutes / 60, minutes % 60)
    }
}

struct HomeTimeZoneView: View {
    @Bindable var model: AppModel
    @State private var showPicker = false
    @State private var error: String?
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "globe.americas.fill").font(.system(size: 46)).foregroundStyle(StepStyle.green)
                    Text(TimeZonePresentation.city(model.settings.timezone)).font(.largeTitle.bold())
                    Text(TimeZonePresentation.name(model.settings.timezone)).foregroundStyle(StepStyle.muted)
                    Text(TimeZonePresentation.offset(model.settings.timezone)).font(.caption).foregroundStyle(StepStyle.muted)
                }.frame(maxWidth: .infinity).padding(.vertical, 22)
            }.listRowBackground(StepStyle.surface)
            Section {
                Label("Your day starts at midnight", systemImage: "moon")
                    .foregroundStyle(.white).padding(.vertical, 4)
                Text("Steps and daily goals follow this time zone. It stays the same when you travel, keeping your history consistent.")
                    .font(.subheadline).foregroundStyle(StepStyle.muted)
                if model.settings.startedAt == nil {
                    Button("Choose home time zone") { showPicker = true }
                }
            } footer: {
                Text(model.settings.startedAt == nil ? "Choose your home time zone before you start tracking." : "Your home time zone was set when you started tracking.")
            }.listRowBackground(StepStyle.surface)
            if let error { Text(error).foregroundStyle(StepStyle.orange) }
        }.navigationTitle("Home time zone").navigationBarTitleDisplayMode(.inline).stepSurface()
            .sheet(isPresented: $showPicker) {
                NavigationStack {
                    TimeZonePicker(selection: Binding(get: { model.settings.timezone }, set: { value in
                        guard model.settings.startedAt == nil else { return }
                        let previous = model.settings.timezone
                        model.settings.timezone = value
                        do { try model.repository.context.save(); error = nil }
                        catch { model.settings.timezone = previous; self.error = "Couldn't save your time zone. Please try again." }
                    }))
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showPicker = false } } }
                }
            }
    }
}

struct TimeZonePicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var zones: [String] {
        TimeZone.knownTimeZoneIdentifiers.filter {
            search.isEmpty || "\(TimeZonePresentation.city($0)) \(TimeZonePresentation.name($0)) \($0)".localizedCaseInsensitiveContains(search)
        }.sorted { TimeZonePresentation.city($0).localizedStandardCompare(TimeZonePresentation.city($1)) == .orderedAscending }
    }
    var body: some View {
        List(zones, id: \.self) { identifier in
            Button {
                selection = identifier
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(TimeZonePresentation.city(identifier)).foregroundStyle(.white)
                        Text(TimeZonePresentation.name(identifier)).font(.caption).foregroundStyle(StepStyle.muted)
                    }
                    Spacer()
                    if identifier == selection { Image(systemName: "checkmark").foregroundStyle(StepStyle.green) }
                }.padding(.vertical, 3)
            }.accessibilityIdentifier("timezone-\(identifier)").listRowBackground(StepStyle.surface)
        }.searchable(text: $search, prompt: "Search city or time zone")
            .navigationTitle("Choose your city").navigationBarTitleDisplayMode(.inline).stepSurface()
    }
}

struct PrivacySettingsView: View {
    var body: some View {
        List {
            Section("On your iPhone") {
                Label("Your personal history stays here", systemImage: "iphone")
                Text("Steps and goals are saved on this phone. Open the app regularly to save recent readings. Removing the app can remove this history.")
            }.listRowBackground(StepStyle.surface)
            Section("Only share when you choose") {
                Text("An account is optional. With your consent, Supabase stores your profile, account settings and the step totals you share with private groups.")
                Text("Current group members can see your name, picture and eligible steps. Your personal goal, email and full history stay private.")
            }.listRowBackground(StepStyle.surface)
            Section("Your choices") {
                Text("Shared group totals are kept for 30 days. Leaving a group removes your shared steps from that group. You can remove your photo or delete your account in Profile & account.")
                Text("A photo someone has already downloaded cannot be recalled. Group sharing does not back up your full history.")
            }.listRowBackground(StepStyle.surface)
        }.navigationTitle("Privacy & data").navigationBarTitleDisplayMode(.inline).stepSurface()
    }
}
