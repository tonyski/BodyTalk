import SwiftUI

@main
struct BodyTalkApp: App {
    @State private var today = TodayViewModel()
    @Environment(\.scenePhase) private var scenePhase
    /// 系统时间跳变（过零点、改时区、手动改时间）时加一，让到点重读的计时重新算
    @State private var clockRevision = 0

    init() {
        _ = Perf.launchedAt
        MorningNotifier.registerDelegate()
        WatchSync.shared.activate()
        // 读当前订阅、听续费和退款，并把凭证报给后台
        Membership.shared.start()
        // iCloud 同步：本地写过文件就让它看看有没有要上传的；启动时先拉一轮云端
        SharedStore.onWrite = { Task { await CloudSync.shared.noteLocalWrite() } }
        SharedStore.isDemo = { TodayPipeline.isDemo }
        Task { await CloudSync.shared.start() }
        // 手表同步了新的睡眠 / HRV / 体能训练时，在后台重算天气、刷新小组件和早安推送
        if HealthKitSource.isAvailable, !TodayPipeline.isDemo {
            HealthKitSource().startBackgroundUpdates {
                await Outputs.healthChanged()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            // 三页左右滑：记录（过去）· 今天 · 训练（未来）；设置、对话、详情从今天这一页进入
            HomePager(model: today)
                .onReceive(NotificationCenter.default.publisher(for: WatchSync.didImportRecord)) { _ in
                    guard scenePhase == .active, !TodayPipeline.isDemo else { return }
                    Task { await today.load() }
                }
                // 开着 App 时在推送上答了体感：和手表同步来的一样，重读一遍
                .onReceive(NotificationCenter.default.publisher(for: MorningNotifier.didRecordFeeling)) { _ in
                    guard scenePhase == .active, !TodayPipeline.isDemo else { return }
                    Task { await today.load() }
                }
                // 开着 App 时手表把新的睡眠、训练同步进了「健康」：重读一遍，首页跟着更新
                .onReceive(NotificationCenter.default.publisher(for: Outputs.healthDidChange)) { _ in
                    guard scenePhase == .active, !TodayPipeline.isDemo else { return }
                    Task { await today.load() }
                }
                // iCloud 拉到了别的设备（或重装前）的数据并写回了本地：重读一遍
                .onReceive(NotificationCenter.default.publisher(for: CloudSync.didApplyRemote)) { _ in
                    guard scenePhase == .active, !TodayPipeline.isDemo else { return }
                    Task { await today.load() }
                }
                // 一直开在前台、屏幕常亮时不会经过「回到前台」：过零点（系统会发时间跳变通知）
                // 和到了晚间模式的时刻都要自己重读，不然过了 21 点还是白天的建议、过了零点还是昨天的天气
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    clockRevision += 1
                    guard scenePhase == .active else { return }
                    Task { await today.load() }
                }
                .task(id: "\(scenePhase == .active)-\(clockRevision)") {
                    guard scenePhase == .active else { return }
                    while let next = SummaryBuilder.nextEveningSwitch(after: Date()) {
                        // 过了那一刻 1 秒再读，确保读到时已经算晚间
                        try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 1))
                        guard !Task.isCancelled else { return }
                        await today.load()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    // 上次「删除全部数据」时后台没删成：这时补删（没有待删就什么都不做）
                    Task { try? await DeviceAuth.shared.finishPendingDeletion(baseURL: AIConfig.backendURL) }
                    Task { await Membership.shared.refresh() }
                    Task { await CloudSync.shared.start() }
                    // 看过了：今天早上那条不用再推，已经送达的也收起
                    Task { await MorningNotifier.markSeen() }
                }
        }
    }
}
