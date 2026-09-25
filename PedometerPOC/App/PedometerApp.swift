import SwiftUI
import SwiftData
import AuthenticationServices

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
                    model?.settings.startedAt = model?.boundaries.days(ending: Date(), count: 7).last?.start
                    try model?.setGoal(10000)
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
    @State private var selectedTab = 0
    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack { TodayView(model: model, showHistory: { selectedTab = 1 }) }.tabItem { Label("Today", systemImage: "chart.bar.fill") }.tag(0)
            NavigationStack { HistoryView(model: model) }
                .tabItem { Label("History", systemImage: "calendar") }.tag(1)
            NavigationStack { GroupsView(model: model) }
                .tabItem { Label("Groups", systemImage: "person.3") }.tag(2)
            NavigationStack { SettingsView(model: model) }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .background(StepStyle.background)
        .id(model.owner)
        .tint(StepStyle.green)
        .preferredColorScheme(.dark)
        .fontDesign(.rounded)
        .task {
            model.setForegroundActive(scenePhase == .active)
            model.startNetworkMonitoring(); await model.restoreAccount(); await model.refresh()
        }
        .task { await model.watchAuth() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(AppModel.foregroundPollSeconds)) } catch { return }
                if scenePhase == .active { await model.tick() }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                if scenePhase == .active { await model.sync.perform(model: model) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            model.setForegroundActive(phase == .active)
            if phase == .active { model.endBackground(); Task { await model.refresh() } }
            else if phase == .background { model.enterBackground() } else { model.suspend() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in Task { try? await model.signOut() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in Task { await model.refresh() } }
    }
}
