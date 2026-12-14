import SwiftUI

@main
struct FreedomPasswordiOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.session)
                .environment(model.clipboard)
                .environment(model.cloudSync)
                .task { await model.start() }
        }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(to: phase) }
    }
}
