import Foundation
import Testing

/// 手表和小组件读的快照：iPhone 和手表可能不是同一个版本，新加的字段不能让旧数据读不出来
struct WidgetSnapshotTests {
    @Test func oldSnapshotWithoutDemoFlagStillDecodes() throws {
        // 加「演示」标记之前的 iPhone 发来的样子：没有 isDemo
        let json = #"{"date":0,"weather":"showers","headline":"今天别硬上。","action":"轻松跑 30 分钟","updatedAt":0}"#
        let snapshot = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.weather == .showers)
        #expect(snapshot.isDemo == nil)
        #expect(!snapshot.showsDemoTag)
    }

    @Test func demoFlagRoundTrips() throws {
        let snapshot = WidgetSnapshot(
            date: Date(timeIntervalSinceReferenceDate: 0), weather: nil, headline: "告诉我今天感觉怎么样。",
            action: "", updatedAt: Date(timeIntervalSinceReferenceDate: 0), isDemo: true)
        let decoded = try JSONDecoder().decode(WidgetSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(decoded == snapshot)
        #expect(decoded.showsDemoTag)
    }
}
