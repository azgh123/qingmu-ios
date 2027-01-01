import SwiftUI

@main
struct QingmuApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var library = LocalMediaStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(library)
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
