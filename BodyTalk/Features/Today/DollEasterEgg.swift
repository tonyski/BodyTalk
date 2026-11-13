import SwiftUI

/// 彩蛋：向《死亡搁浅》致敬。偶人本来就是挂在背包上的小布偶。
/// 点一下偶人会冒一个「赞」，连点几下偶人会说一句不太正经的话，几秒后回到正常的那句。
/// 台词全是原创短句，不引用游戏原文。
enum DollEasterEgg {
    /// 连点几下触发一句台词
    static let tapsForLine = 5

    static func line(for weather: Weather, on date: Date = .now) -> String {
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        // 11 月 8 日：初代发售的日子
        if day.month == 11, day.day == 8 {
            return "11 月 8 日。有一条很长的路，是从今天开始走的。"
        }
        // 状态好的日子可以玩；阵雨、雷雨只说暖心、让人歇着的话，不开玩笑
        switch weather {
        case .sunny, .cloudy: return (common + specific(for: weather)).randomElement()!
        case .showers, .storm: return specific(for: weather).randomElement()!
        }
    }

    private static let common = [
        "Keep on keeping on.",
        "给你点了个赞。不用回，我知道你收到了。",
        "我只是个挂在包上的小布偶，但我一直看着你。",
        "你和身体之间的连接已建立，信号满格。",
        "今天要送达的货物只有一件：你自己。别摔了。",
        "路线规划：床 → 厨房 → 训练 → 床。",
    ]

    private static func specific(for weather: Weather) -> [String] {
        switch weather {
        // 天气是身体状态的比喻：台词里不提真实的雨和伞，和偶人平时的说法保持一致
        case .sunny:
            ["信号满格。出发吧，送货员。", "今天负重上限拉满，放心背。"]
        case .cloudy:
            ["按计划送货，别抄没走过的近路。", "云多了点，路还是好走的。"]
        case .showers:
            ["今天货少背点，路慢慢走。", "我在呢。走慢一点也算数。"]
        case .storm:
            ["这种天气就该待在安全屋里，洗个澡，睡一觉。", "今天只有一件货要送：把自己送回床上。"]
        }
    }
}

/// 点赞时从偶人头顶飘起来的「+1」。
struct LikeBurst: View {
    @State private var rise = false

    var body: some View {
        Label("+1", systemImage: "hand.thumbsup.fill")
            .font(.headline.weight(.bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.22), in: Capsule())
            // 从挂绳圈右边起飞，只往上飘一小段就淡出：不压挂绳圈，也碰不到上面的对话框
            .offset(x: 44, y: rise ? -24 : 8)
            .opacity(rise ? 0 : 1)
            .onAppear {
                withAnimation(.easeOut(duration: 0.9)) { rise = true }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
