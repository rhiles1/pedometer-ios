import SwiftUI
import SwiftData

@main
struct PedometerApp: App {
    @State private var model: AppModel?
    @State private var startupError: String?
    var body: some Scene {
        WindowGroup {
            Group {
                if let model { RootView(model: model) }
                else if let startupError { ContentUnavailableView("Local storage unavailable", systemImage: "externaldrive.badge.exclamationmark", description: Text(startupError)) }
                else { ProgressView("Opening your history…") }
            }.task {
                guard model == nil, startupError == nil else { return }
                do {
                    let schema = Schema([StepDaySnapshot.self, PersonalSettings.self, GoalDaySnapshot.self, PendingStepSync.self, RemoteCache.self])
                    #if DEMO
                    let configuration = ModelConfiguration("Demo", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
                    let provider: any StepProvider = MockStepProvider()
                    #else
                    let configuration = ModelConfiguration("PhoneHistory", schema: schema, cloudKitDatabase: .none)
                    let provider: any StepProvider = CoreMotionStepProvider()
                    #endif
                    let container = try ModelContainer(for: schema, configurations: [configuration])
                    model = try AppModel(container: container, provider: provider)
                } catch { startupError = error.localizedDescription }
            }
        }
    }
}

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        TabView {
            NavigationStack { TodayView(model: model) }.tabItem { Label("Today", systemImage: "figure.walk") }
            NavigationStack { HistoryView(model: model) }
                .tabItem { Label("History", systemImage: "chart.bar") }
            NavigationStack { GroupsView(model: model) }
                .tabItem { Label("Groups", systemImage: "person.3") }
            NavigationStack { ProfileView(model: model) }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        .id(model.owner)
        .tint(.teal)
        .safeAreaInset(edge: .top) {
            if model.isDemo { Text("DEMO • Synthetic steps • Cloud disabled").font(.caption.bold()).frame(maxWidth: .infinity).padding(8).background(.yellow) }
        }
        .task { await model.restoreAccount(); await model.refresh() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if scenePhase == .active { await model.tick() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refresh() } } else { model.suspend() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in Task { await model.refresh() } }
    }
}

struct TodayView: View {
    @Bindable var model: AppModel
    @State private var showGoal = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Label("iPhone only", systemImage: "iphone").font(.subheadline).foregroundStyle(.secondary)
                Text(model.today.map { $0.steps.formatted() } ?? "—")
                    .font(.system(size: 76, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
                    .accessibilityLabel(model.today.map { "\($0.steps) steps today" } ?? "Steps unavailable")
                Text("steps today").font(.title3)
                Button(model.settings.startedAt == nil ? "Choose goal & home timezone" : "Edit personal goal") { showGoal = true }
                if let day = model.today {
                    ProgressView(value: min(Double(day.steps) / Double(model.settings.goal), 1))
                    Text("\(Int(Double(day.steps) / Double(model.settings.goal) * 100))% of your goal").font(.headline)
                    Text("\(max(0, model.settings.goal - day.steps).formatted()) to your \(model.settings.goal.formatted()) goal")
                    Text("Measured through \(day.measuredThrough.formatted(date: .omitted, time: .shortened))").font(.caption)
                }
                Text(model.motionState.message)
                if model.social.userID != nil {
                    Label(model.sync.status, systemImage: "icloud")
                    if let synced = model.sync.lastSuccess { Text("Cloud accepted \(synced.formatted(date: .omitted, time: .shortened))").font(.caption) }
                }
                if let error = model.sensorError { Label(error, systemImage: "exclamationmark.triangle") }
                if let error = model.storageError { Label(error, systemImage: "externaldrive.badge.exclamationmark") }
                if !model.settings.motionEnabled {
                    Button("Enable Motion & Fitness") { Task { await model.enableMotion() } }.buttonStyle(.borderedProminent).disabled(model.settings.startedAt == nil)
                } else if model.motionState == .denied {
                    Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                } else {
                    Button("Refresh steps") { Task { await model.refresh() } }.disabled(model.isRefreshing)
                }
                Text("Open the app regularly to save recent history. Your iPhone keeps only about seven days available for retrieval.").font(.footnote).foregroundStyle(.secondary)
            }.padding(24)
        }.navigationTitle("Today").sheet(isPresented: $showGoal) { GoalEditor(model: model) }
    }
}
