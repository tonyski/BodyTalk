import SwiftUI

/// 授权前说明页，也用作授权被拒 / 读不到数据时的引导页。
struct HealthPermissionView: View {
    struct Action {
        let title: String
        let run: () async -> Void
    }

    let pose: DollView.Pose
    let title: String
    let message: String
    /// 按钮上方的一行小字提示（比如下一步该怎么点）
    var hint: String? = nil
    /// 第一个是主按钮，其余是文字按钮
    var actions: [Action] = []

    /// 正在执行的按钮。执行期间所有按钮变灰，免得连点触发两次授权或两次进演示
    @State private var running: Int?

    var body: some View {
        VStack(spacing: 16) {
            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 18) {
                        AnimatedDoll(pose: pose, size: 150)
                        Text(title)
                            .font(.system(.title2, design: .rounded).weight(.bold))
                            .multilineTextAlignment(.center)
                        Text(message)
                            .font(.body)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                            .opacity(0.9)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .frame(minHeight: geo.size.height)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
            }

            if let hint {
                Text(hint)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.85)
            }

            VStack(spacing: 8) {
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    Button {
                        guard running == nil else { return }
                        running = index
                        Task {
                            await action.run()
                            running = nil
                        }
                    } label: {
                        if index == 0 {
                            Text(action.title)
                                .opacity(running == 0 ? 0 : 1)
                                .overlay {
                                    if running == 0 {
                                        ProgressView()
                                            .tint(Color.ink)
                                    }
                                }
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .foregroundStyle(Color.ink)
                                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        } else {
                            Text(action.title)
                                .font(.callout.weight(.medium))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .disabled(running != nil)
                    .opacity(running != nil && running != index ? 0.5 : 1)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }
}
