import UIKit

enum HealthApp {
    /// 打开系统「健康」App（查权限、看原始记录）
    @MainActor static func open() {
        guard let url = URL(string: "x-apple-health://") else { return }
        UIApplication.shared.open(url)
    }
}
