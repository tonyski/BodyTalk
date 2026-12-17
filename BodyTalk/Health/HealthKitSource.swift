import Foundation
import HealthKit
import UIKit

protocol HealthDataSource: Sendable {
    func fetch(now: Date, lookbackDays: Int) async throws -> RawHealthData
}

/// HealthKit 封装：只读 HRV、静息心率、睡眠、体能训练、步数，按天聚合后交给 SummaryBuilder。
struct HealthKitSource: HealthDataSource {
    /// 全 App 共用一个：每个 HKHealthStore 都各带一条到「健康」的连接，按苹果建议只留一个
    private static let sharedStore = HKHealthStore()
    private let store = HealthKitSource.sharedStore
    private let calendar = Calendar.current

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.stepCount),
            HKQuantityType(.workoutEffortScore),
            HKQuantityType(.estimatedWorkoutEffortScore),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
        ]
    }

    /// 弹过一次系统授权框就记下，不管用户选了什么
    private static let promptedKey = "health.authorizationPrompted"

    /// 弹过「健康」授权框（不管点了允许还是不允许）。没弹过却在演示里的，是从引导页「先看演示」进来的新用户
    static var hasPrompted: Bool { UserDefaults.standard.bool(forKey: promptedKey) }

    /// 还没弹过授权框时返回 true。HealthKit 不透露「读」权限是否被拒，
    /// 所以被拒只能靠「读不到任何数据」来推断。
    /// 在系统授权页点「不允许」时，系统不记任何选择，状态还是 .shouldRequest。只看系统状态的话，
    /// 拒绝的人会一直被送回说明页、再弹授权框，出不去。所以弹过一次就不再拦，
    /// 往下走到首页，由首页告诉用户读不到数据、去「健康」里打开或先看演示。
    func shouldRequestAuthorization() async -> Bool {
        if UserDefaults.standard.bool(forKey: Self.promptedKey) { return false }
        guard let status = try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes) else {
            return false
        }
        // 删了重装的老用户：「健康」还记得当初的选择，不会再弹框。这时也记成弹过，
        // 不然 hasPrompted 一直是 false，进演示会被当成还没授权的新用户（「用我的数据开始」、不推小组件）
        if status != .shouldRequest { UserDefaults.standard.set(true, forKey: Self.promptedKey) }
        return status == .shouldRequest
    }

    func requestAuthorization() async throws {
        defer {
            UserDefaults.standard.set(true, forKey: Self.promptedKey)
            UserDefaults.standard.set(true, forKey: Self.addedTypesPromptedKey)
        }
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// 老用户当初授权时还没有后来新增的类型（1.2 的「努力程度」、后来的步数），`promptedKey` 又挡住了再次弹框。
    /// 在有上下文的地方补弹一次，系统只列出新增的类型；弹过就不再弹。以后再加类型，换一个 key
    private static let addedTypesPromptedKey = "health.authorizationPrompted.steps"

    /// 补弹了授权框返回 true（调用方据此重读数据）
    func requestAddedTypesIfNeeded() async -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.promptedKey), !defaults.bool(forKey: Self.addedTypesPromptedKey) else {
            return false
        }
        guard let status = try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes),
              status == .shouldRequest
        else {
            defaults.set(true, forKey: Self.addedTypesPromptedKey)
            return false
        }
        defaults.set(true, forKey: Self.addedTypesPromptedKey)
        try? await store.requestAuthorization(toShare: [], read: Self.readTypes)
        return true
    }

    // MARK: - 经期记录

    /// 经期记录不放进 `readTypes`：引导页不问，只在用户第一次跟偶人说「生理期」时问一次。
    /// 只读出血记录，不读预测、怀孕、避孕
    static var cycleType: HKCategoryType { HKCategoryType(.menstrualFlow) }

    /// 问过经期记录的授权（不管点了什么）。没问过就不读，省一次查询
    private static let cyclePromptedKey = "health.authorizationPrompted.cycle"

    static var hasPromptedCycle: Bool { UserDefaults.standard.bool(forKey: cyclePromptedKey) }

    /// 补弹了授权框返回 true（调用方据此重读数据）。没给过「健康」权限的、问过的，都不弹
    func requestCycleIfNeeded() async -> Bool {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: Self.promptedKey), !defaults.bool(forKey: Self.cyclePromptedKey) else { return false }
        defaults.set(true, forKey: Self.cyclePromptedKey)
        let types: Set<HKObjectType> = [Self.cycleType]
        guard let status = try? await store.statusForAuthorizationRequest(toShare: [], read: types),
              status == .shouldRequest
        else { return false }
        try? await store.requestAuthorization(toShare: [], read: types)
        return true
    }

    /// 近 `days` 天记过出血的日子。推算经前要 3 次经期，往回看 120 天
    static let cycleLookbackDays = 120

    private func menstrualFlowDays(to end: Date) async throws -> Set<Date> {
        guard Self.hasPromptedCycle,
              let start = calendar.date(byAdding: .day, value: -Self.cycleLookbackDays, to: calendar.startOfDay(for: end))
        else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.cycleType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        // 「无」是用户特意记下的没来，不算
        let none = HKCategoryValueVaginalBleeding.none.rawValue
        return Set(samples.filter { $0.value != none }.map { calendar.startOfDay(for: $0.startDate) })
    }

    func fetch(now: Date, lookbackDays: Int = 42) async throws -> RawHealthData {
        let today = calendar.startOfDay(for: now)
        // 日常回填 7 天用 42 天窗口；首次建档回填 30 天时扩到 60 天，确保第 -29 天也有完整 30 天基线
        let span = max(lookbackDays, 42)
        guard let start = calendar.date(byAdding: .day, value: -span, to: today) else {
            return RawHealthData()
        }

        async let hrv = dailyAverages(
            .heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), from: start, to: now)
        async let rhr = dailyAverages(
            .restingHeartRate, unit: .count().unitDivided(by: .minute()), from: start, to: now)
        async let sleep = sleepNights(from: start, to: now)
        async let workouts = workouts(from: start, to: now)
        async let steps = dailySums(.stepCount, unit: .count(), from: start, to: now)
        async let flow = menstrualFlowDays(to: now)

        // 单项失败（比如该类型没数据或没授权）不影响其他项。
        // 只有「手机锁着、健康数据加密读不了」例外：这时每项都是空的，不是真没数据，整次读取作废，
        // 不然空结果会被当成「什么都没有」存下来，盖掉今天的天气、这周的训练和推送
        var locked: Error?
        func settle<T>(_ error: Error, empty: T) -> T {
            if Self.isLocked(error) { locked = error }
            return empty
        }
        let hrvDaily: [Date: Double]
        do { hrvDaily = try await hrv } catch { hrvDaily = settle(error, empty: [:]) }
        let restingHRDaily: [Date: Double]
        do { restingHRDaily = try await rhr } catch { restingHRDaily = settle(error, empty: [:]) }
        let sleepNights: [Date: SleepNight]
        do { sleepNights = try await sleep } catch { sleepNights = settle(error, empty: [:]) }
        let workoutList: [WorkoutEntry]
        do { workoutList = try await workouts } catch { workoutList = settle(error, empty: []) }
        let stepsDaily: [Date: Double]
        do { stepsDaily = try await steps } catch { stepsDaily = settle(error, empty: [:]) }
        let flowDays: Set<Date>
        do { flowDays = try await flow } catch { flowDays = settle(error, empty: []) }
        if let locked { throw locked }
        return RawHealthData(
            hrvDaily: hrvDaily,
            restingHRDaily: restingHRDaily,
            sleepNights: sleepNights,
            workouts: workoutList,
            stepsDaily: stepsDaily,
            menstrualFlowDays: flowDays
        )
    }

    /// 手机锁着时「健康」数据加密，查询会报这个错
    static func isLocked(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorDatabaseInaccessible
    }

    // MARK: - 后台更新

    /// 手表把新的睡眠 / HRV / 静息心率 / 体能训练同步过来时唤醒 App，重算天气、刷新小组件和推送。
    /// 需要 HealthKit Background Delivery 能力；系统不保证每次都按时送达。
    /// 重复调用（启动时一次、授权后补一次、退出演示后再补一次）会先停掉上一批监听再注册，不会一次变化回调好几遍
    func startBackgroundUpdates(onChange: @escaping @Sendable () async -> Void) {
        if let previous = Self.observers.take() {
            for query in previous.queries { previous.store.stop(query) }
        }
        let types: [HKSampleType] = [
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKObjectType.workoutType(),
        ]
        // 4 种数据各有一个监听，启动和后台推送时常常一起回调：合并成一次刷新，不同时跑好几遍
        let gate = RefreshGate(work: onChange)
        var started: [HKObserverQuery] = []
        for type in types {
            let first = FirstCallback()
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                // HealthKit 的 completion 不是 Sendable，包一层带进 Task；必须调用，否则系统会停止唤醒
                let done = CompletionBox(completion)
                let isRegistrationEcho = first.take()
                Task {
                    // 监听一注册系统就先回调一次，不代表有新数据。App 开在前面时，注册它的那一刻本来就在读一遍
                    // （冷启动、授权后、退出演示后），再跑一遍是重复的；被「健康」在后台唤起时，这一次就是要处理的那次
                    if isRegistrationEcho, await MainActor.run(body: { UIApplication.shared.applicationState != .background }) {
                        done.call()
                        return
                    }
                    await gate.refresh()
                    done.call()
                }
            }
            store.execute(query)
            started.append(query)
            // 体能训练结束同步回来后立刻唤醒刷新打勾与小组件；其余指标按小时即可
            let frequency: HKUpdateFrequency = type == HKObjectType.workoutType() ? .immediate : .hourly
            store.enableBackgroundDelivery(for: type, frequency: frequency) { _, _ in }
        }
        Self.observers.put(ObserverRegistry.Batch(store: store, queries: started))
    }

    /// 正在跑的那批后台监听（和执行它们的 store），下次注册前停掉
    private static let observers = ObserverRegistry()

    // MARK: - 查询

    private func dailyAverages(
        _ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date
    ) async throws -> [Date: Double] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(identifier), predicate: predicate),
            options: .discreteAverage,
            anchorDate: calendar.startOfDay(for: start),
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var result: [Date: Double] = [:]
        for stats in collection.statistics() {
            if let average = stats.averageQuantity() {
                result[calendar.startOfDay(for: stats.startDate)] = average.doubleValue(for: unit)
            }
        }
        return result
    }

    /// 按天求和（步数）。iPhone 和手表都记时由系统去重
    private func dailySums(
        _ identifier: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date, to end: Date
    ) async throws -> [Date: Double] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(identifier), predicate: predicate),
            options: .cumulativeSum,
            anchorDate: calendar.startOfDay(for: start),
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var result: [Date: Double] = [:]
        for stats in collection.statistics() {
            if let sum = stats.sumQuantity() {
                result[calendar.startOfDay(for: stats.startDate)] = sum.doubleValue(for: unit)
            }
        }
        return result
    }

    private func sleepNights(from start: Date, to end: Date) async throws -> [Date: SleepNight] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let deepValue = HKCategoryValueSleepAnalysis.asleepDeep.rawValue
        let entries = samples
            .filter { asleepValues.contains($0.value) }
            .map { (interval: DateInterval(start: $0.startDate, end: $0.endDate), isDeep: $0.value == deepValue) }
        return SummaryBuilder.aggregateSleepNights(asleep: entries, calendar: calendar)
    }

    private func workouts(from start: Date, to end: Date) async throws -> [WorkoutEntry] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        async let samplesTask = descriptor.result(for: store)
        async let effortsTask = workoutEffortScores(matching: predicate)

        let samples = try await samplesTask
        let efforts = await effortsTask
        let energyType = HKQuantityType(.activeEnergyBurned)

        let entries = samples.map { workout -> WorkoutEntry in
            let minutes = workout.duration / 60
            let kcal = workout.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            let distanceMeters = workout.totalDistance?.doubleValue(for: .meter())
            let sport = Self.sport(for: workout.workoutActivityType)
            let effort = efforts[workout.uuid]
            let isWatch = workout.sourceRevision.productType?.hasPrefix("Watch") == true
            return WorkoutEntry(
                date: workout.startDate,
                minutes: minutes,
                intensity: SummaryBuilder.calibratedIntensity(
                    kcal: kcal, minutes: minutes, sport: sport, effortScore: effort),
                sport: sport,
                workoutID: workout.uuid.uuidString,
                endDate: workout.endDate,
                activityName: Self.activityName(for: workout.workoutActivityType),
                sourceName: workout.sourceRevision.source.name,
                effortScore: effort,
                isAppleWatch: isWatch,
                isCasualActivity: Self.isCasualActivity(for: workout.workoutActivityType),
                distanceMeters: distanceMeters,
                kcal: kcal
            )
        }
        return SummaryBuilder.deduplicateWorkouts(entries)
    }

    /// 读取 iOS 18 原生体能训练努力程度（优先用户自评，否则系统估算）；未授权或无数据时静默回退为空字典。
    private func workoutEffortScores(matching predicate: NSPredicate) async -> [UUID: Double] {
        let descriptor = HKWorkoutEffortRelationshipQueryDescriptor(
            predicate: predicate, anchor: nil, option: .mostRelevant)
        guard let result = try? await descriptor.result(for: store) else { return [:] }
        let unit = HKUnit.appleEffortScore()
        var scores: [UUID: Double] = [:]
        for relationship in result.relationships {
            // 优先取整场训练的努力分（activity == nil），避免铁三/多段训练的子分段覆盖整场结果
            let id = relationship.workout.uuid
            if relationship.activity != nil, scores[id] != nil { continue }
            guard let sample = relationship.samples?.first as? HKQuantitySample,
                  sample.quantity.is(compatibleWith: unit)
            else { continue }
            let value = sample.quantity.doubleValue(for: unit)
            if value > 0 { scores[id] = value }
        }
        return scores
    }

    // MARK: - 辅助

    /// 把 HealthKit 的训练类型归成 BodyTalk 的大类；高频混合/有氧归为 .mixed（明细仍保留原始名称）。
    static func sport(for type: HKWorkoutActivityType) -> Profile.Sport? {
        switch type {
        case .running, .trackAndField: .running
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining: .strength
        case .cycling: .cycling
        case .swimming: .swimming
        case .basketball, .soccer, .tennis, .badminton, .tableTennis, .volleyball, .pickleball, .squash,
             .golf, .baseball, .softball, .americanFootball, .rugby, .handball, .hockey, .lacrosse: .ball
        case .yoga, .pilates, .barre: .yoga
        case .hiking, .walking: .walking
        case .flexibility, .cooldown, .preparationAndRecovery: .mobility
        case .highIntensityIntervalTraining, .mixedCardio, .elliptical, .rowing, .stairClimbing, .stairs,
             .stepTraining, .jumpRope, .cardioDance, .socialDance, .boxing, .kickboxing, .martialArts,
             .climbing, .downhillSkiing, .crossCountrySkiing, .snowboarding, .skatingSports, .swimBikeRun: .mixed
        default: nil
        }
    }

    /// 日常低门槛活动（手表自动识别的散步、练后整理、冥想太极）：
    /// 短于 25 分钟时不自动勾掉跑步/力量计划，也不污染常练类型推断；但当用户本身在练徒步快走/拉伸或单次 ≥25 分钟时照常计入。
    static func isCasualActivity(for type: HKWorkoutActivityType) -> Bool {
        switch type {
        case .walking, .cooldown, .preparationAndRecovery, .mindAndBody, .taiChi: true
        default: false
        }
    }

    /// 给训练明细卡和 AI 工具看的本地化运动名称，避免 HIIT / 划船机 / 椭圆机等全变成「其他」。
    static func activityName(for type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: L10n.pick(zhHans: "跑步", zhHant: "跑步", en: "Running")
        case .trackAndField: L10n.pick(zhHans: "田径", zhHant: "田徑", en: "Track & Field")
        case .traditionalStrengthTraining: L10n.pick(zhHans: "传统力量", zhHant: "傳統肌力", en: "Traditional Strength")
        case .functionalStrengthTraining: L10n.pick(zhHans: "功能力量", zhHant: "功能肌力", en: "Functional Strength")
        case .coreTraining: L10n.pick(zhHans: "核心训练", zhHant: "核心訓練", en: "Core Training")
        case .crossTraining: L10n.pick(zhHans: "交叉训练", zhHant: "交叉訓練", en: "Cross Training")
        case .highIntensityIntervalTraining: "HIIT"
        case .cycling: L10n.pick(zhHans: "骑行", zhHant: "騎車", en: "Cycling")
        case .swimming: L10n.pick(zhHans: "游泳", zhHant: "游泳", en: "Swimming")
        case .walking: L10n.pick(zhHans: "步行", zhHant: "步行", en: "Walking")
        case .hiking: L10n.pick(zhHans: "徒步", zhHant: "健行", en: "Hiking")
        case .yoga: L10n.pick(zhHans: "瑜伽", zhHant: "瑜珈", en: "Yoga")
        case .pilates: L10n.pick(zhHans: "普拉提", zhHant: "皮拉提斯", en: "Pilates")
        case .barre: L10n.pick(zhHans: "把杆塑形", zhHant: "把杆塑形", en: "Barre")
        case .flexibility: L10n.pick(zhHans: "拉伸", zhHant: "伸展", en: "Stretching")
        case .cooldown: L10n.pick(zhHans: "放松整理", zhHant: "緩和伸展", en: "Cooldown")
        case .preparationAndRecovery: L10n.pick(zhHans: "热身恢复", zhHant: "熱身恢復", en: "Warmup & Recovery")
        case .mindAndBody: L10n.pick(zhHans: "身心放松", zhHant: "身心放鬆", en: "Mind & Body")
        case .taiChi: L10n.pick(zhHans: "太极", zhHant: "太極", en: "Tai Chi")
        case .basketball: L10n.pick(zhHans: "篮球", zhHant: "籃球", en: "Basketball")
        case .soccer: L10n.pick(zhHans: "足球", zhHant: "足球", en: "Soccer")
        case .tennis: L10n.pick(zhHans: "网球", zhHant: "網球", en: "Tennis")
        case .badminton: L10n.pick(zhHans: "羽毛球", zhHant: "羽球", en: "Badminton")
        case .tableTennis: L10n.pick(zhHans: "乒乓球", zhHant: "桌球", en: "Table Tennis")
        case .volleyball: L10n.pick(zhHans: "排球", zhHant: "排球", en: "Volleyball")
        case .pickleball: L10n.pick(zhHans: "匹克球", zhHant: "匹克球", en: "Pickleball")
        case .squash: L10n.pick(zhHans: "壁球", zhHant: "壁球", en: "Squash")
        case .elliptical: L10n.pick(zhHans: "椭圆机", zhHant: "橢圓機", en: "Elliptical")
        case .rowing: L10n.pick(zhHans: "划船机", zhHant: "划船機", en: "Rowing")
        case .stairClimbing, .stairs, .stepTraining: L10n.pick(zhHans: "爬楼有氧", zhHant: "爬樓梯有氧", en: "Stair Cardio")
        case .jumpRope: L10n.pick(zhHans: "跳绳", zhHant: "跳繩", en: "Jump Rope")
        case .cardioDance, .socialDance: L10n.pick(zhHans: "有氧舞蹈", zhHant: "有氧舞蹈", en: "Cardio Dance")
        case .boxing, .kickboxing, .martialArts: L10n.pick(zhHans: "搏击", zhHant: "拳擊", en: "Boxing")
        case .climbing: L10n.pick(zhHans: "攀岩", zhHant: "攀岩", en: "Climbing")
        case .downhillSkiing, .crossCountrySkiing, .snowboarding: L10n.pick(zhHans: "滑雪", zhHant: "滑雪", en: "Skiing")
        case .skatingSports: L10n.pick(zhHans: "滑冰", zhHant: "滑冰", en: "Skating")
        case .mixedCardio: L10n.pick(zhHans: "混合有氧", zhHant: "混合有氧", en: "Mixed Cardio")
        case .swimBikeRun: L10n.pick(zhHans: "铁人三项", zhHant: "鐵人三項", en: "Triathlon")
        default: L10n.pick(zhHans: "体能训练", zhHant: "體能訓練", en: "Workout")
        }
    }
}

/// 后台刷新同一时间只跑一次。
/// 正在跑时又来了请求：排一次在它之后跑（新数据可能来得晚，这一次要看得到）；
/// 已经排着一次还没开始，后来的请求直接等它，不再多排。
private actor RefreshGate {
    private let work: @Sendable () async -> Void
    /// 最近排上的那次刷新
    private var latest: Task<Void, Never>?
    /// latest 是否已经开始跑：开始后才读数据，之后来的请求就不能再搭它
    private var latestStarted = false

    init(work: @escaping @Sendable () async -> Void) {
        self.work = work
    }

    func refresh() async {
        if let latest, !latestStarted {
            await latest.value
            return
        }
        let previous = latest
        let task = Task {
            await previous?.value
            latestStarted = true
            await work()
        }
        latest = task
        latestStarted = false
        await task.value
    }
}

/// 存当前那批后台监听。注册可能来自启动、授权和退出演示，加锁保证不会两批同时留着
private final class ObserverRegistry: @unchecked Sendable {
    struct Batch {
        let store: HKHealthStore
        let queries: [HKObserverQuery]
    }

    private let lock = NSLock()
    private var current: Batch?

    func take() -> Batch? {
        lock.withLock {
            defer { current = nil }
            return current
        }
    }

    func put(_ batch: Batch) {
        lock.withLock { current = batch }
    }
}

/// 每个监听的第一次回调是注册时系统自动给的那一次
private final class FirstCallback: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = true

    func take() -> Bool {
        lock.withLock {
            defer { pending = false }
            return pending
        }
    }
}

private struct CompletionBox: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func call() { handler() }
}
