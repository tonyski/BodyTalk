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
            // 三页左右滑：记录（过去）· 今天 · 训练（未来）；设置、对话、详情从今天这一页进入
            HomePager(model: today)
        }
    }
}
