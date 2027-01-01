import SwiftUI

@main
struct QingmuApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settings = AppSettings()
    @StateObject private var library = LocalMediaStore()
    @StateObject private var steamAuth = SteamAuthManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(library)
                .environmentObject(steamAuth)
                .preferredColorScheme(settings.appearance.colorScheme)
                .tint(Color.wfAccent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            Color.wfPage.ignoresSafeArea()
            if settings.noticeAccepted {
                HomeView()
            } else {
                UsageNoticeGateView()
            }
        }
    }
}
