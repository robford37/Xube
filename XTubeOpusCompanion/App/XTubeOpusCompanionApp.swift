import SwiftUI

@main
struct XTubeOpusCompanionApp: App {
    @State private var model = CompanionModel()

    var body: some Scene {
        WindowGroup {
            CompanionRootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(CompanionTheme.accent)
                .onOpenURL { model.open($0) }
                .task { await model.launch() }
        }
    }
}
