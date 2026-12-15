import StoreKit
import SwiftUI

/// 付费墙底部，和排课、编辑训练这些半屏页同一套：小节标题 + 一条选项条选年付月付（SegmentedOptionBar）→ 主按钮（PrimarySheetButton）→ 一行小字。
/// 苹果审核要的都在：每档价格写在选项上，小字写周期、试用后扣多少、可取消，下面是使用条款和隐私政策；恢复购买在付费墙顶栏。
/// 只管选和点，买、确认会员和报错交给 PaywallView
struct PaywallPlanPicker: View {
    /// 按 Membership.productIDs 排好（年付在前）
    let products: [Product]
    /// 能免费试用的方案：商品 ID →「前 1 周」
    let trialPeriods: [String: String]
    /// 年付比月付省百分之几
    let savedPercent: Int?
    /// 正在买或正在和后台确认：按钮不能再点（顶栏在转圈）
    let isBusy: Bool
    let onPurchase: (Product) -> Void

    @State private var selectedID = Membership.productIDs[0]

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    private var selected: Product? {
        products.first { $0.id == selectedID } ?? products.first
    }

    var body: some View {
        if let selected {
            VStack(spacing: 10) {
                // 和排课弹窗的「一周练几天」一样：小节标题，右边灰字说年付省多少
                SheetSectionHeader(
                    title: L10n.pick(zhHans: "选个方案", zhHant: "選個方案", en: "Choose a plan"),
                    hint: savedPercent.map {
                        L10n.pick(zhHans: "年付比按月付省 \($0)%", zhHant: "年付比按月付省 \($0)%", en: "Save \($0)% with yearly")
                    }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                // 选项上写「年付 ¥19.99」：名字和价格一眼看完，周期和扣费在下面那行小字
                SegmentedOptionBar(
                    options: products.map(\.id),
                    selection: selected.id,
                    height: 40,
                    label: { id in
                        guard let product = products.first(where: { $0.id == id }) else { return "" }
                        return "\(product.displayName) \(product.displayPrice)"
                    }
                ) { selectedID = $0 }
                PrimarySheetButton(title: trialPeriods[selected.id] != nil
                    ? L10n.pick(zhHans: "免费试用", zhHant: "免費試用", en: "Start Free Trial")
                    : L10n.pick(zhHans: "订阅", zhHant: "訂閱", en: "Subscribe")) {
                    onPurchase(selected)
                }
                .disabled(isBusy)
                .opacity(isBusy ? 0.5 : 1)
                finePrint(selected)
            }
            .padding(.top, 8)
            .sensoryFeedback(.selection, trigger: selectedID)
        }
    }

    /// 试用后扣多少（「随时可以取消」标题下的徽章已经说了）；没试用时说自动续订、可取消。
    /// 下面是使用条款和隐私政策
    private func finePrint(_ product: Product) -> some View {
        let price = Self.price(product)
        let renewal = if let trial = trialPeriods[product.id] {
            L10n.pick(zhHans: "\(trial)免费，之后 \(price)", zhHant: "\(trial)免費，之後 \(price)",
                      en: "\(trial) free, then \(price)")
        } else {
            L10n.pick(zhHans: "\(price)，自动续订，可随时取消", zhHant: "\(price)，自動續訂，可隨時取消",
                      en: "\(price), renews automatically. Cancel anytime")
        }
        return VStack(spacing: 4) {
            Text(renewal)
            HStack(spacing: 6) {
                Link(L10n.pick(zhHans: "使用条款", zhHant: "使用條款", en: "Terms of Use"), destination: Self.terms)
                Text(verbatim: "·")
                Link(L10n.pick(zhHans: "隐私政策", zhHant: "隱私權政策", en: "Privacy Policy"), destination: WebsitePage.privacy.url)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .tint(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 「¥19.99/年」：价格和周期写在一起
    private static func price(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return product.displayPrice }
        let unit = switch period.unit {
        case .day: L10n.pick(zhHans: "天", zhHant: "天", en: "day")
        case .week: L10n.pick(zhHans: "周", zhHant: "週", en: "week")
        case .month: L10n.pick(zhHans: "月", zhHant: "月", en: "month")
        default: L10n.pick(zhHans: "年", zhHant: "年", en: "year")
        }
        return "\(product.displayPrice)/\(unit)"
    }
}
