import SwiftUI

@main
struct GlassIPTVApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .preferredColorScheme(scheme)
                .onAppear { Haptics.enabled = store.haptics }
                .onChange(of: store.haptics) { _, value in Haptics.enabled = value }
        }
    }

    private var scheme: ColorScheme? {
        switch store.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
