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
        VStack(spacing: 18) {
            Spacer()
            DollView(pose: pose, size: 150)
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .opacity(0.9)
            Spacer()
            if let hint {
                Text(hint)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .opacity(0.85)
            }
            VStack(spacing: 6) {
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
                                    if running == 0 { ProgressView() }
                                }
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .foregroundStyle(Color(red: 0.2, green: 0.27, blue: 0.4))
                                .padding(.bottom, 6)
                        } else {
                            Text(action.title)
                                .font(.callout.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                        }
                    }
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
