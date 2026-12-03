// 生成 App 图标：墨蓝底上的偶人大头特写，扁平纯色画法。用法见 Tools/make-icon.sh
// 图标单独画（不复用 DollView）：1024 画布上按图标比例重新调过五官和围巾，小尺寸下也认得出
import AppKit
import SwiftUI

private let cloth = Color(red: 0.98, green: 0.95, blue: 0.88)
private let ink = Color(red: 0.15, green: 0.19, blue: 0.29)
private let scarf = Color(red: 0.95, green: 0.46, blue: 0.30)
private let sky = Color(red: 0.18, green: 0.22, blue: 0.34)

private func line(_ ctx: inout GraphicsContext, _ a: CGPoint, _ b: CGPoint, width: CGFloat, shading: GraphicsContext.Shading) {
    var p = Path(); p.move(to: a); p.addLine(to: b)
    ctx.stroke(p, with: shading, style: StrokeStyle(lineWidth: width, lineCap: .round))
}

struct AppIcon: View {
    var body: some View {
        Canvas { ctx, _ in
            let full = CGRect(x: 0, y: 0, width: 1024, height: 1024)
            let head = CGPoint(x: 512, y: 468)
            let r: CGFloat = 286
            let u = r / 17   // 和 DollView 同一套五官比例：头半径 17 个单位

            // 扁平画法：全部纯色块，不用渐变、高光和投影
            ctx.fill(Path(full), with: .color(sky))

            // 挂环：和偶人头顶一样的挂绳
            let loopColor = GraphicsContext.Shading.color(cloth.opacity(0.55))
            line(&ctx, CGPoint(x: 512, y: head.y - r + 6), CGPoint(x: 512, y: 132), width: 16, shading: loopColor)
            ctx.stroke(Path(ellipseIn: CGRect(x: 487, y: 82, width: 50, height: 50)), with: loopColor, lineWidth: 16)

            // 身体：露出肩膀一截，带一道缝线
            ctx.fill(Path(roundedRect: CGRect(x: 322, y: 690, width: 380, height: 460), cornerRadius: 150, style: .continuous),
                     with: .color(cloth))
            var seam = Path()
            seam.move(to: CGPoint(x: 512, y: 860)); seam.addLine(to: CGPoint(x: 512, y: 1024))
            ctx.stroke(seam, with: .color(ink.opacity(0.3)), style: StrokeStyle(lineWidth: 11, lineCap: .round, dash: [22, 24]))

            // 头
            ctx.fill(Path(ellipseIn: CGRect(x: head.x - r, y: head.y - r, width: 2 * r, height: 2 * r)), with: .color(cloth))

            // 五官：和 App 里的偶人同款，圆点眼 + 弯嘴 + 淡腮红
            for dx in [-6.0, 6.0] {
                let e = CGPoint(x: head.x + dx * u, y: head.y - 1 * u)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 2.1 * u, y: e.y - 2.1 * u, width: 4.2 * u, height: 4.2 * u)), with: .color(ink))
            }
            for dx in [-10.0, 10.0] {
                ctx.fill(Path(ellipseIn: CGRect(x: head.x + dx * u - 2.8 * u, y: head.y + 3.4 * u - 1.6 * u, width: 5.6 * u, height: 3.2 * u)),
                         with: .color(scarf.opacity(0.28)))
            }
            var mouth = Path()
            mouth.move(to: CGPoint(x: head.x - 4.6 * u, y: head.y + 5.5 * u))
            mouth.addQuadCurve(to: CGPoint(x: head.x + 4.6 * u, y: head.y + 5.5 * u), control: CGPoint(x: head.x, y: head.y + 10.5 * u))
            ctx.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 1.8 * u, lineCap: .round))

            // 围巾：一圈绕脖子 + 一截垂下的尾巴，纯色
            line(&ctx, CGPoint(x: 628, y: 770), CGPoint(x: 652, y: 950), width: 88, shading: .color(scarf))
            ctx.fill(Path(roundedRect: CGRect(x: 298, y: 702, width: 428, height: 112), cornerRadius: 56, style: .continuous),
                     with: .color(scarf))
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
func renderIcon(to output: String) throws {
    let renderer = ImageRenderer(content: AppIcon())
    renderer.scale = 1
    guard let cgImage = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    else {
        fatalError("渲染失败")
    }
    try png.write(to: URL(fileURLWithPath: output))
    print("已生成 \(output)")
}

let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
try MainActor.assumeIsolated {
    try renderIcon(to: output)
}
