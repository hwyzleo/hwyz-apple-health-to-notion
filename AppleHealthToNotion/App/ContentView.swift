import SwiftUI

struct ContentView: View {
    @StateObject private var model = MainViewModel()
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }
                .tag(0)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(1)
        }
        .environmentObject(model)
    }
}

#Preview {
    ContentView()
}
