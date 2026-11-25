import SwiftUI

@main
struct BodyTalkApp: App {
    @State private var today = TodayViewModel()

    init() {
        MorningNotifier.registerDelegate()
        WatchSync.shared.activate()
        // 手表同步了新的睡眠 / HRV / 体能训练时，在后台重算天气、刷新小组件和早安推送
        if HealthKitSource.isAvailable, !TodayPipeline.isDemo {
            HealthKitSource().startBackgroundUpdates {
                await Outputs.refreshInBackground()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            // 只有一个主屏；这一周（含周日来信）、设置、对话、详情都从主屏进入
            TodayView(model: today)
        }
    }
}
