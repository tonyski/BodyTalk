import Foundation
import HealthKit

protocol HealthDataSource: Sendable {
    func fetch(now: Date) async throws -> RawHealthData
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
        defer { UserDefaults.standard.set(true, forKey: Self.promptedKey) }
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    func fetch(now: Date) async throws -> RawHealthData {
        let today = calendar.startOfDay(for: now)
        // 30 天基线 + 回填过去 7 天各自的基线，再多留几天余量
        guard let start = calendar.date(byAdding: .day, value: -42, to: today) else {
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
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                // HealthKit 的 completion 不是 Sendable，包一层带进 Task；必须调用，否则系统会停止唤醒
                let done = CompletionBox(completion)
                Task {
                    await onChange()
                    done.call()
                }
            }
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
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
        let energyType = HKQuantityType(.activeEnergyBurned)
        return try await descriptor.result(for: store).map { workout in
            let minutes = workout.duration / 60
            let kcal = workout.statistics(for: energyType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
            return WorkoutEntry(
                date: workout.startDate,
                minutes: minutes,
                intensity: Self.intensity(kcal: kcal, minutes: minutes),
                sport: Self.sport(for: workout.workoutActivityType)
            )
        }
    }

    // MARK: - 辅助

    /// 把 HealthKit 的训练类型归成几大类，用来推断主要运动。
    static func sport(for type: HKWorkoutActivityType) -> Profile.Sport? {
        switch type {
        case .running: .running
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining: .strength
        case .cycling: .cycling
        case .swimming: .swimming
        case .basketball, .soccer, .tennis, .badminton, .tableTennis, .volleyball, .pickleball, .squash: .ball
        case .yoga, .pilates: .yoga
        // 日常走路（手表自动识别的散步）、练后整理、冥想太极不算「常练类型」：
        // 记得多，容易盖过真正在练的项目，让推断出的主要运动偏成徒步或拉伸
        case .hiking: .walking
        case .flexibility: .mobility
        default: nil
        }
    }

    /// 用每分钟活动能量粗估强度：约 7 kcal/min 记为 1（中等），限制在 0.5–2.5。
    static func intensity(kcal: Double?, minutes: Double) -> Double {
        guard let kcal, minutes > 0 else { return 1 }
        return min(max(kcal / minutes / 7, 0.5), 2.5)
    }
}

private struct CompletionBox: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func call() { handler() }
}
