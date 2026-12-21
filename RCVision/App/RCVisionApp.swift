import SwiftUI

@main
struct RCVisionApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(.dark)
                .onAppear { model.setActive(scenePhase == .active) }
                .onChange(of: scenePhase) { phase in model.setActive(phase == .active) }
        }
    }
}
