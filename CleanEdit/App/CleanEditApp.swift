import SwiftUI

@main
struct CleanEditApp: App {
    @StateObject private var model = AppModel()

    init() { CleanSettings.registerDefaults() }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(model)
        }
    }
}
