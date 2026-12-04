import SwiftUI
import WatchKit

@main
struct BodyTalkWatchApp: App {
    @WKApplicationDelegateAdaptor(WorkoutRecoveryDelegate.self) private var workoutRecovery
    @State private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchHomeView(model: model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { model.sync() }
                }
        }
    }
}

final class WorkoutRecoveryDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await WatchWorkout.shared.recover() }
    }
}
