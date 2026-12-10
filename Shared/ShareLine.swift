import Foundation

/// 分享天气卡上偶人那句话：去掉带数字的分句（「HRV 比平时还高 5 ms」「睡了 6.5 小时」），
/// 健康数字不跟着图片出去，剩下的语气照旧。全是数字的话返回 nil，由调用方换成不带数字的天气说明
enum ShareLine {
    private static let breaks: Set<Character> = ["，", ",", "。", "！", "!", "？", "?", "；", ";", "、"]
    private static let enders: Set<Character> = ["。", "！", "!", "？", "?", "."]

    static func withoutNumbers(_ text: String) -> String? {
        // 按分句切开，每段带着它后面的标点；英文的句点只在后面跟空格或到结尾时才算断句，免得把 6.5 切开
        var clauses: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            current.append(char)
            let next = index + 1 < chars.count ? chars[index + 1] : nil
            let isBreak = breaks.contains(char) || (char == "." && (next == nil || next == " "))
            if isBreak {
                clauses.append(current)
                current = ""
            }
        }
        if !current.isEmpty { clauses.append(current) }

        // 只认阿拉伯数字（含全角）：Character.isNumber 会把「一点」「两天」里的汉字也算成数字
        let kept = clauses.filter { !$0.unicodeScalars.contains { CharacterSet.decimalDigits.contains($0) } }
        var result = kept.joined().trimmingCharacters(in: .whitespaces)
        // 开头不能是标点或连接词前的空格；结尾的逗号换成句号
        while let first = result.first, breaks.contains(first) || first == "." || first == " " {
            result.removeFirst()
        }
        guard result.contains(where: { $0.isLetter }) else { return nil }
        if let last = result.last, breaks.contains(last), !enders.contains(last) {
            result.removeLast()
            result.append(result.unicodeScalars.contains { $0.value > 0x2E80 } ? "。" : ".")
        }
        // 英文去掉了句首后，首字母大写
        if let first = result.first, first.isLowercase {
            result = first.uppercased() + result.dropFirst()
        }
        return result
    }
}
