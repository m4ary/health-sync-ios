import SwiftUI

@main
struct HealthSyncApp: App {
    @State private var model: SyncModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = SyncModel()
        _model = State(initialValue: model)
        // Background tasks have to be registered before launch finishes.
        model.registerBackgroundTasks()
        // HealthKit can relaunch the app in the background with no window, so
        // observing starts here rather than in a view.
        Task { await model.start() }
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: Task { await model.sync(userInitiated: false) }
            case .background: Task { await model.didEnterBackground() }
            default: break
            }
        }
    }
}
