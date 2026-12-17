import XCTest

/// 改前 / 改后对照截图：按同一套步骤点开各个界面，存成 <编号>-<语言>-light.png。
/// 语言和输出目录从环境变量读（xcodebuild 传 TEST_RUNNER_SHOTS_LANG / TEST_RUNNER_SHOTS_OUT）。
/// 每种语言跑之前要先删掉 App（run.sh 会做）：演示记录和这周安排不会自己清。
final class ShotsUITests: XCTestCase {
    private var app: XCUIApplication!
    private let lang = ProcessInfo.processInfo.environment["SHOTS_LANG"] ?? "zh"
    private var outDir: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHOTS_OUT"] ?? "/tmp/bt-shots-out", isDirectory: true)
    }
    private var isZh: Bool { lang == "zh" }

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    }

    private func launch(scenario: String) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-debug.demoScenario", scenario,
            "-debug.race", "tenK",
            "-AppleLanguages", isZh ? "(zh-Hans)" : "(en)",
            "-AppleLocale", isZh ? "zh_CN" : "en_US",
        ]
        app.launch()
        sleep(3)
    }

    private func shot(_ name: String, wait: UInt32 = 2) {
        sleep(wait)
        let data = XCUIScreen.main.screenshot().pngRepresentation
        let url = outDir.appendingPathComponent("\(name)-\(lang)-light.png")
        try? data.write(to: url)
    }

    private func label(_ zh: String, _ en: String) -> String { isZh ? zh : en }

    private func button(_ zh: String, _ en: String) -> XCUIElement {
        app.buttons[label(zh, en)].firstMatch
    }

    private func buttonContaining(_ zh: String, _ en: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label(zh, en))).firstMatch
    }

    private func buttonStarting(_ zh: String, _ en: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label(zh, en))).firstMatch
    }

    @discardableResult
    private func tap(_ element: XCUIElement, _ what: String) -> Bool {
        guard element.waitForExistence(timeout: 6) else {
            XCTFail("找不到：\(what)")
            return false
        }
        element.tap()
        return true
    }

    /// 关掉最上面的半屏弹窗：先找右上角的关闭 / 取消，找不到就往下拖
    private func closeSheet() {
        for (zh, en) in [("关闭", "Close"), ("取消", "Cancel")] {
            let b = button(zh, en)
            if b.exists, b.isHittable { b.tap(); sleep(1); return }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        sleep(1)
    }

    private func scrollSheetUp() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
    }

    func testBeforeAfterShots() {
        // ── 晴天演示 + 10 公里比赛 ──
        launch(scenario: "sunny")
        tap(button("训练", "Training"), "训练页")

        // a. 训练页顶部：倒计时胶囊 + 标题（这周还空着）
        shot("a")

        // b. 比赛计划
        if tap(buttonStarting("10 公里", "10K"), "比赛倒计时胶囊") {
            shot("b")
            scrollSheetUp()
            shot("b2")
            scrollSheetUp()
            shot("b3")
            // c. 计划里点「改」→ 定比赛弹窗
            if tap(button("改", "Edit"), "比赛计划里的「改」") {
                shot("c")
                closeSheet()
            } else {
                closeSheet()
            }
        }

        // f. 安排这周
        if tap(button("开启这一周", "Start My Week"), "开启这一周") {
            shot("f")
            if tap(button("自定义", "Custom"), "自定义") {
                shot("f2")
                // 改后是系统提示框：打「飞盘」截 f3，再取消
                let field = app.alerts.textFields.firstMatch
                if field.waitForExistence(timeout: 3) {
                    field.typeText("飞盘")
                    shot("f3")
                    app.alerts.buttons[label("取消", "Cancel")].tap()
                } else {
                    let cancel = button("取消", "Cancel")
                    if cancel.exists, cancel.isHittable { cancel.tap() }
                }
                sleep(1)
            }
            tap(buttonContaining("让偶人排这周", "Have Dollman Plan"), "让偶人排这周")
            sleep(4)
        }

        // a 的另一种状态：已经排好这周
        shot("a2")

        // e. 想怎么调
        if tap(button("调整这周安排", "Adjust this week"), "调整") {
            shot("e")
            closeSheet()
        }

        // j. 训练偏好（训练目标 + 备赛脚注）
        if tap(button("训练偏好", "Preferences"), "训练偏好") {
            shot("j")
            // c 的另一条入口：偏好里点「备赛」
            if tap(buttonStarting("备赛", "Race prep"), "备赛") {
                shot("c2")
                closeSheet()
            }
            closeSheet()
        }

        // h. 今天页路牌：体感选「累」→「生理期」
        tap(button("今天", "Today"), "今天页")
        if tap(button("今天感觉累", "Feeling Tired today"), "今天感觉累") {
            tap(button("生理期", "On my period"), "生理期")
            shot("h", wait: 4)
        }

        // ── 雷雨演示：今天改成休息，补记一次跑步 → 长按「改成没练」 ──
        launch(scenario: "storm")
        tap(button("训练", "Training"), "训练页")
        if tap(button("更多", "More"), "更多"),
           tap(button("记一次训练", "Log a Workout"), "记一次训练"),
           tap(button("记好了", "Save Workout"), "记好了") {
            sleep(2)
            closeSheet()
        }
        let todayRow = buttonStarting("今天、", "Today, ")
        if todayRow.waitForExistence(timeout: 6) {
            todayRow.press(forDuration: 1.2)
            shot("i", wait: 2)
        } else {
            XCTFail("找不到今天那一行")
        }
    }
}
