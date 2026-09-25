import SwiftUI

struct GoalEditor: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var target = "10000"
    @State private var timezone = TimeZone.current.identifier
    @State private var error: String?
    @FocusState private var customFocused: Bool
    var presets: some View {
        ForEach([5000, 8000, 10000, 15000, 20000, 30000], id: \.self) { value in
            Button(value.formatted()) { target = String(value); customFocused = false }
                .buttonStyle(.bordered)
                .tint(target == String(value) ? StepStyle.green : StepStyle.muted)
                .frame(maxWidth: .infinity)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 4) {
                        Text((Int(target) ?? 0).formatted()).font(.system(size: 48, weight: .medium, design: .rounded)).foregroundStyle(StepStyle.green)
                        Text("steps a day").font(.subheadline).foregroundStyle(StepStyle.muted)
                    }.frame(maxWidth: .infinity).padding(.vertical, 10)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 10) { presets }
                    Button("Custom", systemImage: "pencil") { customFocused = true }
                    HStack {
                        Text("Custom goal")
                        TextField("Steps", text: $target).keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing).focused($customFocused)
                            .accessibilityLabel("Custom goal in steps").accessibilityIdentifier("goalInput")
                    }
                } header: { Text("Choose your goal") } footer: {
                    Text("Changes apply to today and future days. Your past goals stay the same.")
                }.listRowBackground(StepStyle.surface)
                if model.settings.startedAt == nil {
                    Section {
                        NavigationLink { TimeZonePicker(selection: $timezone) } label: {
                            LabeledContent("Home time zone", value: TimeZonePresentation.city(timezone))
                        }
                    } footer: { Text("Your day resets at midnight here, even when you travel.") }
                        .listRowBackground(StepStyle.surface)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.navigationTitle("Daily goal").navigationBarTitleDisplayMode(.inline).stepSurface().toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let value = Int(target), (1...Int(Int32.max)).contains(value) else { error = "Enter a positive whole number."; return }
                        if model.settings.startedAt == nil { model.settings.timezone = timezone }
                        do { try model.setGoal(value); dismiss() } catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("saveGoal")
                }
            }
            .onAppear { target = String(model.settings.goal); timezone = model.settings.timezone }
        }
    }
}
