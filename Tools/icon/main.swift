// 生成 App 图标：天空渐变 + 偶人。用法见 Tools/make-icon.sh
import AppKit
import SwiftUI

@MainActor
func renderIcon(to output: String) throws {
    let icon = ZStack {
        LinearGradient(
            colors: [Color(red: 0.16, green: 0.50, blue: 0.93), Color(red: 0.98, green: 0.74, blue: 0.45)],
            startPoint: .top, endPoint: .bottom)
        DollView(pose: .cheer, size: 760)
            .offset(y: 20)
    }
    .frame(width: 1024, height: 1024)

    let renderer = ImageRenderer(content: icon)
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
