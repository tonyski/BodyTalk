import SwiftUI

/// 天空上的下拉面板：首页三页顶上的菜单都用它，不用系统 Menu。
/// 系统菜单在天空上是一块灰白，弹出收起有一拍停顿；这里是半透明深色玻璃，从按钮处弹簧展开。
/// 点面板外任何地方收起，那一下也不会误点到底下的东西。
extension View {
    /// - alignment: 面板贴按钮的哪一边（.topLeading / .topTrailing）
    /// - offsetY: 面板顶边离按钮顶边多远，通常是按钮热区高度
    func skyDropdown<Panel: View>(
        isPresented: Binding<Bool>,
        alignment: Alignment = .topLeading,
        offsetY: CGFloat = 42,
        @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        modifier(SkyDropdownModifier(isPresented: isPresented, alignment: alignment, offsetY: offsetY, panel: panel))
    }
}

private struct SkyDropdownModifier<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let alignment: Alignment
    let offsetY: CGFloat
    let panel: () -> Panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 按钮在屏幕上的位置、面板宽度：面板贴着按钮放会伸出屏幕时，往里挪到留出页边距
    @State private var anchorFrame: CGRect = .zero
    @State private var panelWidth: CGFloat = 0
    private static var margin: CGFloat { 12 }

    private var anchor: UnitPoint {
        alignment.horizontal == .trailing ? .topTrailing : .topLeading
    }

    private var screenWidth: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.bounds.width ?? 0
    }

    /// 横向挪多少：左对齐时右边伸出就往左挪（不越过左页边），右对齐时左边伸出就往右挪
    private var offsetX: CGFloat {
        let width = screenWidth
        guard panelWidth > 0, width > 0, anchorFrame != .zero else { return 0 }
        if alignment.horizontal == .trailing {
            let overflow = Self.margin - (anchorFrame.maxX - panelWidth)
            return overflow > 0 ? overflow : 0
        }
        let overflow = anchorFrame.minX + panelWidth - (width - Self.margin)
        return overflow > 0 ? -min(overflow, max(anchorFrame.minX - Self.margin, 0)) : 0
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    Color.white.opacity(0.001)
                        .frame(width: 4000, height: 4000)
                        .gesture(DragGesture(minimumDistance: 0).onEnded { _ in
                            withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { isPresented = false }
                        })
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: alignment) {
                if isPresented {
                    panel()
                        .background(SkyPanelBackground())
                        .foregroundStyle(.white)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
                        .offset(x: offsetX, y: offsetY)
                        .transition(
                            reduceMotion ? .opacity : .scale(scale: 0.86, anchor: anchor).combined(with: .opacity)
                        )
                        .accessibilityAddTraits(.isModal)
                        // 旁白用户两指擦除手势收起（点外面收起的那层对旁白不可见）
                        .accessibilityAction(.escape) {
                            withAnimation(SkyDropdown.animation(reduceMotion: reduceMotion)) { isPresented = false }
                        }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { anchorFrame = $0 }
            .onDisappear { isPresented = false }
    }
}

enum SkyDropdown {
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.82)
    }
}

/// 下拉面板的玻璃底：深色毛玻璃 + 细白描边 + 柔和投影
struct SkyPanelBackground: View {
    var cornerRadius: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(.ultraThinMaterial)
            .environment(\.colorScheme, .dark)
            .overlay(shape.fill(.black.opacity(0.12)))
            .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
    }
}

/// 面板里的一行操作：图标 + 文字。破坏性操作用天空上的柔橙
struct SkyMenuRow: View {
    let title: String
    let icon: String
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isDestructive ? Color.alertOnSky : .white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(SkyMenuRowStyle())
    }
}

/// 行按下时垫一层浅白，像系统菜单的高亮，但留在玻璃面板的色调里
private struct SkyMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.white.opacity(configuration.isPressed ? 0.12 : 0))
    }
}

/// 面板里分组之间的细线
struct SkyMenuDivider: View {
    var body: some View {
        Rectangle()
            .fill(.white.opacity(0.14))
            .frame(height: 0.5)
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
    }
}
