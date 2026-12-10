import XCTest

final class ShareLineTests: XCTestCase {
    func testDropsClausesWithNumbers() {
        XCTAssertEqual(ShareLine.withoutNumbers("HRV 比平时还高 5 ms，恢复得很好，可以上强度。"), "恢复得很好，可以上强度。")
        XCTAssertEqual(ShareLine.withoutNumbers("恢复得很好，昨晚睡了 6.5 小时，"), "恢复得很好。")
        XCTAssertEqual(
            ShareLine.withoutNumbers("Your HRV is 5 ms above usual, so you're well recovered."),
            "So you're well recovered."
        )
    }

    func testKeepsTextWithoutNumbers() {
        // 汉字数字不算：「一点」「两天」是说法，不是健康数据
        XCTAssertEqual(ShareLine.withoutNumbers("今天放松一点，慢走就好。"), "今天放松一点，慢走就好。")
        XCTAssertEqual(ShareLine.withoutNumbers("休息两天，睡了 ６ 小时。"), "休息两天。")
    }

    func testAllNumbersGivesNil() {
        XCTAssertNil(ShareLine.withoutNumbers("HRV 42 ms，睡了 7 小时。"))
    }
}
