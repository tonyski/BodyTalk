import StoreKitTest
import SwiftUI
import XCTest
@testable import BodyTalk

/// 付费墙截图：以 App 为宿主，用 SKTestSession 加载 StoreKit/Products.storekit 拿到价格，
/// 把 PaywallView 当半屏弹出来，整窗画成图。语言跟 xcodebuild 的 -testLanguage 走。
@MainActor
final class PaywallShotTests: XCTestCase {
    private var session: SKTestSession?

    private var outDir: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS_OUT"] ?? "/tmp/bt-shots-out", isDirectory: true)
    }
    private var lang: String { ProcessInfo.processInfo.environment["SHOTS_LANG"] ?? "zh" }

    override func setUp() async throws {
        // 仓库根目录：本文件在 tmp-shots/harness/HostTests/ 下
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let session = try SKTestSession(contentsOf: root.appendingPathComponent("StoreKit/Products.storekit"))
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        self.session = session
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    func testPaywallGoal() async throws { try await capture(.goal, name: "d-goal") }
    func testPaywallGeneral() async throws { try await capture(.general, name: "d-general") }

    private func capture(_ reason: PaywallView.Reason, name: String) async throws {
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first)
        let host = UIHostingController(rootView: Color(white: 0.55).ignoresSafeArea())
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(500))

        let paywall = UIHostingController(rootView: PaywallView(reason: reason))
        paywall.modalPresentationStyle = .pageSheet
        host.present(paywall, animated: false)
        // 等价格从 StoreKit 回来、顶部动画演完一轮
        try await Task.sleep(for: .seconds(6))
        save(window, "\(name)-\(lang)-light.png")

        // 能滚的话滚到底再截一张（对比表在下面）
        if let scroll = firstScrollView(in: paywall.view), scroll.contentSize.height > scroll.bounds.height {
            let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
            scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
            try await Task.sleep(for: .seconds(1))
            save(window, "\(name)2-\(lang)-light.png")
        }
        paywall.dismiss(animated: false)
        try await Task.sleep(for: .milliseconds(500))
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.isScrollEnabled, !(scroll is UITextView) { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    private func save(_ window: UIWindow, _ file: String) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: outDir.appendingPathComponent(file))
    }
}
