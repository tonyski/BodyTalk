import AppKit

// 用法：swift frame.swift <输入截图> <输出> <大标题> <小标题>
// 画布与原截图同尺寸（1206×2622），上方大字标题，下方缩小的截图带圆角和投影
let args = CommandLine.arguments
guard args.count == 5, let shot = NSImage(contentsOfFile: args[1]),
      let rep = NSBitmapImageRep(data: shot.tiffRepresentation!) else {
    FileHandle.standardError.write("bad args\n".data(using: .utf8)!); exit(1)
}
let W = CGFloat(rep.pixelsWide), H = CGFloat(rep.pixelsHigh)

func sample(_ y: Int) -> NSColor {
    // 取一整行的平均色，避开中间的偶人和文字
    var r = 0.0, g = 0.0, b = 0.0, n = 0.0
    for x in stride(from: 0, to: rep.pixelsWide, by: 6) {
        if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
            r += c.redComponent; g += c.greenComponent; b += c.blueComponent; n += 1
        }
    }
    return NSColor(srgbRed: r / n, green: g / n, blue: b / n, alpha: 1)
}
let top = sample(8), bottom = sample(rep.pixelsHigh - 8)

let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
out.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: out)
let ctx = NSGraphicsContext.current!.cgContext

// 背景：截图自己的天空色，上深下浅，和截图连成一片
NSGradient(starting: top.blended(withFraction: 0.18, of: .black)!, ending: bottom)!
    .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)

// 标题（AppKit 坐标原点在左下）
let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineSpacing = 8
let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
shadow.shadowBlurRadius = 12; shadow.shadowOffset = NSSize(width: 0, height: -3)
// 其他语言用环境变量换字体和字号：繁体 FRAME_FONT=PingFangTC；英文 FRAME_FONT=system FRAME_TITLE_SIZE=76 FRAME_SUB_SIZE=44
let env = ProcessInfo.processInfo.environment
let family = env["FRAME_FONT"] ?? "PingFangSC"
let titleSize = CGFloat(Double(env["FRAME_TITLE_SIZE"] ?? "") ?? 92)
let subSize = CGFloat(Double(env["FRAME_SUB_SIZE"] ?? "") ?? 50)
func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, centerY: CGFloat) {
    let font = NSFont(name: "\(family)-\(weight == .semibold ? "Semibold" : "Regular")", size: size)
        ?? .systemFont(ofSize: size, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(alpha),
                                                .paragraphStyle: para, .shadow: shadow]
    let s = NSAttributedString(string: text, attributes: attrs)
    let box = s.boundingRect(with: NSSize(width: W - 120, height: 400), options: [.usesLineFragmentOrigin])
    s.draw(with: NSRect(x: 60, y: H - centerY - box.height / 2, width: W - 120, height: box.height),
           options: [.usesLineFragmentOrigin])
}
draw(args[3], size: titleSize, weight: .semibold, alpha: 1, centerY: 250)
draw(args[4], size: subSize, weight: .regular, alpha: 0.86, centerY: 390)

// 截图：缩到 78%，圆角加投影
let scale: CGFloat = 0.78
let sw = W * scale, sh = H * scale
let rect = NSRect(x: (W - sw) / 2, y: H - 540 - sh, width: sw, height: sh)
let path = NSBezierPath(roundedRect: rect, xRadius: 64, yRadius: 64)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 60, color: NSColor.black.withAlphaComponent(0.32).cgColor)
NSColor.black.setFill(); path.fill()
ctx.restoreGState()
ctx.saveGState()
path.addClip()
shot.draw(in: rect)
ctx.restoreGState()
NSColor.white.withAlphaComponent(0.22).setStroke(); path.lineWidth = 3; path.stroke()

NSGraphicsContext.restoreGraphicsState()
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
