import SwiftUI

@main
struct GlassIPTVApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.colorScheme) private var systemScheme

    private var dark: Bool {
        switch store.appearance {
        case .system: return systemScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    var body: some View {
        HomeView()
            .environment(\.pal, Pal.make(dark: dark, mono: store.theme == .mono))
            .environment(\.layoutDirection, .rightToLeft)
            .preferredColorScheme(store.appearance.scheme)
            .onAppear { Haptics.enabled = store.haptics }
            .onChange(of: store.haptics) { _, v in Haptics.enabled = v }
    }
}
