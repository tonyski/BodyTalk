import SwiftUI

/// 演示模式切换：顶栏左边的小胶囊，点开在它下面落下一块半透明面板。
/// 三页模式挂在 HomePager 顶栏外层，未开放三页时挂在 TodayView 顶栏。
///
/// 不用系统 Menu：系统菜单弹出、收起都有一拍停顿，选完还要等数据读完标签才变，
/// 看起来像没点上。这里点了马上高亮、标签马上换，面板稍停一下让人看到选中再收起。
struct DemoMenuButton: View {
    let model: TodayViewModel
    @State private var isOpen = false
    @State private var taps = 0
    /// 选完后延迟收起的任务：这期间又点开，就取消它，不把新开的面板关掉
    @State private var closeTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 胶囊上显示的场景。选了「退出演示」后胶囊马上会淡出，这期间不显示「关闭」
    private var shown: DemoScenario {
        let scenario = model.displayedDemoScenario
        return scenario == .off ? model.demoScenario : scenario
    }

    private var openAnimation: Animation { SkyDropdown.animation(reduceMotion: reduceMotion) }

    var body: some View {
        Button {
            closeTask?.cancel()
            withAnimation(openAnimation) { isOpen.toggle() }
        } label: {
            HStack(spacing: 4) {
                // 英文三个标签更宽，带图标的胶囊会压到「Records」：英文只留字和箭头，场景展开面板再看
                if !L10n.isEnglish {
                    Image(systemName: shown.switcherSymbol)
                        .font(.system(size: 11, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                // 胶囊只说「演示」：它是「你在看演示」的标记，三页顶栏一直在。具体哪个场景看图标、展开面板再看。
                // 写场景名（「雷雨」）时紧挨着首页大标题像个天气筛选器，「只有手机」还会顶到「记录」
                Text(L10n.pick(zhHans: "演示", zhHant: "示範", en: "Demo"))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? -180 : 0))
            }
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .opacity(0.9)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .skyChip(in: Capsule())
            // 面板展开时再压深一点，和训练页「⋯」一样
            .background(.black.opacity(isOpen ? 0.08 : 0), in: Capsule())
            .animation(openAnimation, value: shown)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel("演示模式，切换天气或退出演示")
        .accessibilityValue(shown.title)
        .accessibilityHint(isOpen
            ? L10n.pick(zhHans: "收起", zhHant: "收起", en: "Collapse")
            : L10n.pick(zhHans: "展开", zhHant: "展開", en: "Expand"))
        .skyDropdown(isPresented: $isOpen) {
            DemoSwitcherPanel(selected: model.displayedDemoScenario, isTrial: HealthKitSource.isAvailable && !HealthKitSource.hasPrompted) { scenario in
                select(scenario)
            }
        }
        .sensoryFeedback(.selection, trigger: taps)
        .onChange(of: model.isDemo) { _, isDemo in
            if !isDemo { isOpen = false }
        }
    }

    private func close() {
        withAnimation(openAnimation) { isOpen = false }
    }

    private func select(_ scenario: DemoScenario) {
        taps += 1
        guard scenario != model.displayedDemoScenario else {
            close()
            return
        }
        withAnimation(.snappy(duration: 0.22)) {
            model.selectDemoScenario(scenario)
        }
        // 留一拍让人看见选中的高亮滑过去，再收起
        closeTask?.cancel()
        closeTask = Task {
            try? await Task.sleep(for: .milliseconds(scenario == .off ? 80 : 260))
            guard !Task.isCancelled else { return }
            close()
        }
    }
}

/// 落下来的面板：四种天气一排，下面是「只有手机」和「退出演示」。
private struct DemoSwitcherPanel: View {
    let selected: DemoScenario
    /// 从引导页「先看演示」进来、还没授权「健康」的新用户：最后一行是「用我的数据开始」，不是「退出演示」
    let isTrial: Bool
    let onSelect: (DemoScenario) -> Void
    @Namespace private var highlight

    private static let weathers: [(DemoScenario, Weather)] = [
        (.sunny, .sunny), (.cloudy, .cloudy), (.showers, .showers), (.storm, .storm),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.pick(zhHans: "演示场景", zhHant: "示範場景", en: "Demo Scenario"))
                .font(.caption.weight(.semibold))
                .opacity(0.6)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            HStack(spacing: 4) {
                ForEach(Self.weathers, id: \.0) { scenario, weather in
                    tile(scenario) {
                        VStack(spacing: 5) {
                            Image(systemName: weather.symbol)
                                .symbolRenderingMode(.multicolor)
                                .font(.system(size: 22))
                                .frame(height: 26)
                            Text(weather.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                    }
                }
            }
            .padding(.horizontal, 6)

            tile(.phoneOnly) {
                HStack(spacing: 10) {
                    Image(systemName: "iphone")
                        .font(.system(size: 17, weight: .medium))
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(DemoScenario.phoneOnly.title)
                            .font(.subheadline.weight(.medium))
                        Text(L10n.pick(zhHans: "没戴手表时看到的样子", zhHant: "沒戴手錶時看到的樣子", en: "What you see without a Watch"))
                            .font(.caption)
                            .opacity(0.6)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)

            SkyMenuDivider()
                .padding(.vertical, 2)

            Button {
                onSelect(.off)
            } label: {
                // 新用户离开演示是开始正式用：普通颜色、往前走的箭头，不用「退出」加警示色，免得像要删东西
                HStack(spacing: 10) {
                    Image(systemName: isTrial ? "arrow.right.circle" : "xmark.circle")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 26)
                    Text(isTrial
                         ? L10n.pick(zhHans: "用我的数据开始", zhHant: "用我的資料開始", en: "Start with My Data")
                         : L10n.pick(zhHans: "退出演示", zhHant: "退出示範", en: "Exit Demo"))
                        .font(.subheadline.weight(isTrial ? .semibold : .medium))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isTrial ? Color.white : Color.alertOnSky)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleButtonStyle())
            .padding(.bottom, 6)
        }
        .frame(width: 264)
    }

    /// 可选的一格：选中那格垫一块浅色底，换选时这块底滑过去
    private func tile<Label: View>(_ scenario: DemoScenario, @ViewBuilder label: () -> Label) -> some View {
        let isSelected = scenario == selected
        return Button {
            onSelect(scenario)
        } label: {
            label()
                .opacity(isSelected ? 1 : 0.78)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.white.opacity(0.2))
                            .matchedGeometryEffect(id: "selected", in: highlight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityLabel(scenario.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private extension DemoScenario {
    var switcherSymbol: String {
        switch self {
        case .sunny: Weather.sunny.symbol
        case .cloudy: Weather.cloudy.symbol
        case .showers: Weather.showers.symbol
        case .storm: Weather.storm.symbol
        case .phoneOnly: "iphone"
        case .noData: "tray"
        case .off, .accumulating: "sparkles"
        }
    }
}
