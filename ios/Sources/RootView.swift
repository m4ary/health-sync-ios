import SwiftUI

struct RootView: View {
    @Environment(SyncModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if !model.isLoaded {
                ProgressView()
            } else if model.stateUnreadable {
                ContentUnavailableView(
                    "Settings Unavailable", systemImage: "lock.iphone",
                    description: Text("The saved connection could not be read. Unlock your iPhone, then close Health Sync and open it again."))
            } else if model.isConnected {
                StatusView()
            } else {
                ConnectView()
            }
        }
        .onChange(of: model.keepsScreenOn, initial: true) { _, keepsOn in
            UIApplication.shared.isIdleTimerDisabled = keepsOn
        }
        .alert(
            "Health Sync",
            isPresented: Binding(
                get: { model.message != nil },
                set: { if !$0 { model.message = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}
