import SwiftUI

@main
struct OptimazeImagesApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .task {
                    // Skip launch side-effects when the app is only the host for unit tests.
                    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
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
