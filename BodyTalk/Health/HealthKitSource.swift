import Foundation
import HealthKit

protocol HealthDataSource: Sendable {
    func fetch(now: Date, lookbackDays: Int) async throws -> RawHealthData
}

/// HealthKit 封装：只读 HRV、静息心率、睡眠、体能训练，按天聚合后交给 SummaryBuilder。
struct HealthKitSource: HealthDataSource {
    private let store = HKHealthStore()
    private let calendar = Calendar.current

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var readTypes: Set<HKObjectType> {
        [
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.workoutEffortScore),
            HKQuantityType(.estimatedWorkoutEffortScore),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
        ]
    }

    /// 弹过一次系统授权框就记下，不管用户选了什么
    private static let promptedKey = "health.authorizationPrompted"

    /// 还没弹过授权框时返回 true。HealthKit 不透露「读」权限是否被拒，
    /// 所以被拒只能靠「读不到任何数据」来推断。
    /// 在系统授权页点「不允许」时，系统不记任何选择，状态还是 .shouldRequest。只看系统状态的话，
    /// 拒绝的人会一直被送回说明页、再弹授权框，出不去。所以弹过一次就不再拦，
    /// 往下走到首页，由首页告诉用户读不到数据、去「健康」里打开或先看演示。
    func shouldRequestAuthorization() async -> Bool {
        if UserDefaults.standard.bool(forKey: Self.promptedKey) { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes)
        return status == .shouldRequest
    }

    func requestAuthorization() async throws {
        defer {
            UserDefaults.standard.set(true, forKey: Self.promptedKey)
            UserDefaults.standard.set(true, forKey: Self.addedTypesPromptedKey)
        }
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// 1.2 起新增读取「努力程度」：老用户当初授权时还没有这项，`promptedKey` 又挡住了再次弹框。
    /// 在有上下文的地方（打开训练明细）补弹一次，系统只列出新增的类型；弹过就不再弹。
    private static let addedTypesPromptedKey = "health.authorizationPrompted.effort"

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

        // 单项失败（比如该类型没数据或没授权）不影响其他项
        return RawHealthData(
            hrvDaily: (try? await hrv) ?? [:],
            restingHRDaily: (try? await rhr) ?? [:],
            sleepNights: (try? await sleep) ?? [:],
            workouts: (try? await workouts) ?? []
        )
    }

    // MARK: - 后台更新

    /// 手表把新的睡眠 / HRV / 静息心率 / 体能训练同步过来时唤醒 App，重算天气、刷新小组件和推送。
    /// 需要 HealthKit Background Delivery 能力；系统不保证每次都按时送达。
    func startBackgroundUpdates(onChange: @escaping @Sendable () async -> Void) {
        let types: [HKSampleType] = [
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.restingHeartRate),
            HKObjectType.workoutType(),
        ]
        // 4 种数据各有一个监听，启动和后台推送时常常一起回调：合并成一次刷新，不同时跑好几遍
        let gate = RefreshGate(work: onChange)
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                // HealthKit 的 completion 不是 Sendable，包一层带进 Task；必须调用，否则系统会停止唤醒
                let done = CompletionBox(completion)
                Task {
                    await gate.refresh()
                    done.call()
                }
            }
            store.execute(query)
            // 体能训练结束同步回来后立刻唤醒刷新打勾与小组件；其余指标按小时即可
            let frequency: HKUpdateFrequency = type == HKObjectType.workoutType() ? .immediate : .hourly
            store.enableBackgroundDelivery(for: type, frequency: frequency) { _, _ in }
        }
    }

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

    /// 给训练明细卡和 AI 工具看的中文名称，避免 HIIT / 划船机 / 椭圆机等全变成「其他」。
    static func activityName(for type: HKWorkoutActivityType) -> String {
        switch type {
        case .running: "跑步"
        case .trackAndField: "田径"
        case .traditionalStrengthTraining: "传统力量"
        case .functionalStrengthTraining: "功能力量"
        case .coreTraining: "核心训练"
        case .crossTraining: "交叉训练"
        case .highIntensityIntervalTraining: "HIIT"
        case .cycling: "骑行"
        case .swimming: "游泳"
        case .walking: "步行"
        case .hiking: "徒步"
        case .yoga: "瑜伽"
        case .pilates: "普拉提"
        case .barre: "把杆塑形"
        case .flexibility: "拉伸"
        case .cooldown: "放松整理"
        case .preparationAndRecovery: "热身恢复"
        case .mindAndBody: "身心放松"
        case .taiChi: "太极"
        case .basketball: "篮球"
        case .soccer: "足球"
        case .tennis: "网球"
        case .badminton: "羽毛球"
        case .tableTennis: "乒乓球"
        case .volleyball: "排球"
        case .pickleball: "匹克球"
        case .squash: "壁球"
        case .elliptical: "椭圆机"
        case .rowing: "划船机"
        case .stairClimbing, .stairs, .stepTraining: "爬楼有氧"
        case .jumpRope: "跳绳"
        case .cardioDance, .socialDance: "有氧舞蹈"
        case .boxing, .kickboxing, .martialArts: "搏击"
        case .climbing: "攀岩"
        case .downhillSkiing, .crossCountrySkiing, .snowboarding: "滑雪"
        case .skatingSports: "滑冰"
        case .mixedCardio: "混合有氧"
        case .swimBikeRun: "铁人三项"
        default: "体能训练"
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

private struct CompletionBox: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func call() { handler() }
}
