import SwiftUI
import SwiftData
import AuthenticationServices
import Charts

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
                    #if DEBUG
                    let inMemory = ProcessInfo.processInfo.arguments.contains("-ui-testing")
                    #else
                    let inMemory = false
                    #endif
                    let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("PhoneHistory", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                    var excluded = directory; var values = URLResourceValues(); values.isExcludedFromBackup = true; try excluded.setResourceValues(values)
                    let configuration = inMemory
                        ? ModelConfiguration("UITests", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
                        : ModelConfiguration("PhoneHistory", schema: schema, url: directory.appendingPathComponent("history.store"), cloudKitDatabase: .none)
                    let provider: any StepProvider = CoreMotionStepProvider()
                    #endif
                    let container = try ModelContainer(for: schema, configurations: [configuration])
                    model = try AppModel(container: container, provider: provider)
                    #if DEMO
                    try model?.setGoal(8000)
                    model?.settings.motionEnabled = true
                    #endif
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
            if model.isDemo { Text("DEMO • Synthetic steps • Cloud disabled").font(.caption.bold()).frame(maxWidth: .infinity).padding(8).foregroundStyle(.black).background(.yellow) }
        }
        .task { model.startNetworkMonitoring(); await model.restoreAccount(); await model.refresh() }
        .task { await model.watchAuth() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if scenePhase == .active { await model.tick() }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.endBackground(); Task { await model.refresh() } }
            else if phase == .background { model.enterBackground() } else { model.suspend() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in Task { try? await model.signOut() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in Task { await model.refresh() } }
    }
}

struct TodayView: View {
    @Bindable var model: AppModel
    @State private var showGoal = false
    @ScaledMetric(relativeTo: .largeTitle) private var stepSize = 76
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Label("iPhone only", systemImage: "iphone").font(.subheadline).foregroundStyle(.secondary)
                Text(model.today.map { $0.steps.formatted() } ?? "—")
                    .font(.system(size: stepSize, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
                    .accessibilityLabel(model.today.map { "\($0.steps) steps today" } ?? "Steps unavailable")
                Text("steps today").font(.title3)
                Button(model.settings.startedAt == nil ? "Choose goal & home timezone" : "Edit personal goal") { showGoal = true }
                if let day = model.today {
                    ProgressView(value: min(Double(day.steps) / Double(model.settings.goal), 1))
                    Text("\(Int((Double(day.steps) / Double(model.settings.goal) * 100).rounded()))% of your goal").font(.headline)
                    Text("\(max(0, model.settings.goal - day.steps).formatted()) to your \(model.settings.goal.formatted()) goal")
                    Text("Measured through \(day.measuredThrough.formatted(date: .omitted, time: .shortened))").font(.caption)
                }
                if !model.snapshots.isEmpty {
                    VStack(alignment: .leading) {
                        Text("Recent days").font(.headline)
                        Chart(model.boundaries.days(ending: model.now, count: 7).reversed(), id: \.label) { day in
                            if let item = model.snapshots.first(where: { $0.interval == day }) {
                                BarMark(x: .value("Date", item.label), y: .value("Steps", item.steps))
                                    .accessibilityLabel("\(item.label), \(item.steps) steps")
                            }
                        }.chartXScale(domain: model.boundaries.days(ending: model.now, count: 7).reversed().map(\.label)).frame(height: 110).chartXAxis(.hidden)
                    }
                }
                Text(model.motionState.message)
                if !model.online { Label("Offline · local tracking continues", systemImage: "wifi.slash") }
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
