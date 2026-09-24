import SwiftUI

@main
struct PedometerApp: App {
    var body: some Scene {
        WindowGroup { RootView() }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            NavigationStack { Text("iPhone only").navigationTitle("Today") }
                .tabItem { Label("Today", systemImage: "figure.walk") }
            NavigationStack { Text("Your saved days").navigationTitle("History") }
                .tabItem { Label("History", systemImage: "chart.bar") }
            NavigationStack { Text("Private walking groups").navigationTitle("Groups") }
                .tabItem { Label("Groups", systemImage: "person.3") }
            NavigationStack { Text("Your profile").navigationTitle("Profile") }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        #if DEMO
        .safeAreaInset(edge: .top) { Text("DEMO • Synthetic steps • Cloud disabled").font(.caption).padding(8) }
        #endif
    }
}
