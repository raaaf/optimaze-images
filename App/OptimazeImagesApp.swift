import SwiftUI

@main
struct OptimazeImagesApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 480, minHeight: 360)
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView()
        }
    }
}
