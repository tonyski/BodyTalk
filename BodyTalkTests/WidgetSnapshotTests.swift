import Foundation
import Testing

/// 手表和小组件读的快照：iPhone 和手表可能不是同一个版本，新加的字段不能让旧数据读不出来
struct WidgetSnapshotTests {
    @Test func oldSnapshotWithoutDemoFlagStillDecodes() throws {
        // 加「演示 / 已练完 / 晚间」标记之前的 iPhone 发来的样子
        let json = #"{"date":0,"weather":"showers","headline":"今天别硬上。","action":"轻松跑 30 分钟","updatedAt":0}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.weather == .showers)
        #expect(snapshot.isDemo == nil)
        #expect(!snapshot.showsDemoTag)
        #expect(!snapshot.showsDone)
        #expect(!snapshot.showsEvening)
    }

    @Test func demoDoneAndEveningFlagsRoundTrip() throws {
        let snapshot = WidgetSnapshot(
            date: Date(timeIntervalSinceReferenceDate: 0), weather: .sunny, headline: "状态不错。",
            action: "间歇跑 40 分钟", updatedAt: Date(timeIntervalSinceReferenceDate: 0),
            isDemo: true, isDone: true, isEvening: false)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded == snapshot)
        #expect(decoded.showsDemoTag)
        #expect(decoded.showsDone)
        #expect(!decoded.showsEvening)

        // 晚间模式时不把「今晚早点睡」标成已练完
        let evening = WidgetSnapshot(
            date: Date(timeIntervalSinceReferenceDate: 0), weather: .sunny, headline: "早点睡。",
            action: "今晚按平时的时间睡", updatedAt: Date(timeIntervalSinceReferenceDate: 0),
            isDone: true, isEvening: true)
        #expect(evening.showsEvening)
        #expect(!evening.showsDone)
    }
}
