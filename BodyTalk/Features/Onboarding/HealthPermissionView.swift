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
    /// 第一个是主按钮，其余是文字按钮
    var actions: [Action] = []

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
            VStack(spacing: 6) {
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    Button {
                        Task { await action.run() }
                    } label: {
                        if index == 0 {
                            Text(action.title)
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
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }
}
