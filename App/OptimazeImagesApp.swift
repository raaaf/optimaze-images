import SwiftUI

@main
struct OptimazeImagesApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    NotificationManager.requestAuthorizationAtLaunch()
                    _ = WatchManager.shared   // start watching configured folders at launch
                }
        }
        .defaultSize(width: 360, height: 360)
        .defaultPosition(.center)
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
        }
    }
}
