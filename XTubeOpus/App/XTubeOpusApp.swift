import SwiftUI

@main
struct XTubeOpusApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .task { await model.launch() }
                .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(to: phase) }
        }
    }
}
