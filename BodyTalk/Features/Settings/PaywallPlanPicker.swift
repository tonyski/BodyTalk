import StoreKit
import SwiftUI

/// 付费墙底部：两档方案并排（名字和价格，年付挂「省 x%」）→ 一个按钮 → 一行续费说明加使用条款、隐私政策。
/// 苹果审核要的都在：每档价格和周期、试用后扣多少、自动续订可取消、使用条款和隐私政策；恢复购买在付费墙顶栏。
/// 只管选和点，买、确认会员和报错交给 PaywallView
struct PaywallPlanPicker: View {
    /// 按 Membership.productIDs 排好（年付在前）
    let products: [Product]
    /// 能免费试用的方案：商品 ID →「前 1 周」
    let trialPeriods: [String: String]
    /// 年付比月付省百分之几
    let savedPercent: Int?
    /// 正在买或正在和后台确认：按钮转圈、不能再点
    let isBusy: Bool
    let onPurchase: (Product) -> Void

    @State private var selectedID = Membership.productIDs[0]

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    private static let radius: CGFloat = 16

    private var selected: Product? {
        products.first { $0.id == selectedID } ?? products.first
    }

    var body: some View {
        if let selected {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    ForEach(products, id: \.id) { product in
                        planCard(product, isSelected: product.id == selected.id)
                    }
                }
                purchaseButton(selected)
                finePrint(selected)
            }
            // 年付的「省 x%」压在卡片上沿，上面留出它的位置
            .padding(.top, 14)
        }
    }

    /// 一档方案：上面方案名，下面价格；选中的描一圈深色边
    private func planCard(_ product: Product, isSelected: Bool) -> some View {
        Button {
            selectedID = product.id
        } label: {
            VStack(spacing: 2) {
                Text(product.displayName)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(Self.price(product))
                    .font(.headline)
                    .foregroundStyle(WhyStyle.text)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(WhyStyle.card, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                    .strokeBorder(Color.ink, lineWidth: isSelected ? 2 : 0)
            }
            .overlay(alignment: .top) {
                if product.id == Membership.productIDs[0], let savedPercent {
                    Text(L10n.pick(zhHans: "省 \(savedPercent)%", zhHant: "省 \(savedPercent)%", en: "Save \(savedPercent)%"))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.onAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor, in: Capsule())
                        .offset(y: -9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// 能试用写「免费试用」，不能就写「订阅」：价格看方案卡，扣费说明看下面一行
    private func purchaseButton(_ product: Product) -> some View {
        Button {
            onPurchase(product)
        } label: {
            ZStack {
                Text(trialPeriods[product.id] != nil
                     ? L10n.pick(zhHans: "免费试用", zhHant: "免費試用", en: "Start Free Trial")
                     : L10n.pick(zhHans: "订阅", zhHant: "訂閱", en: "Subscribe"))
                    .opacity(isBusy ? 0 : 1)
                if isBusy { ProgressView().tint(Color.onAccent) }
            }
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Color.onAccent)
            .background(Color.accentColor, in: Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(isBusy)
    }

    /// 试用后扣多少（「随时可以取消」标题下的徽章已经说了）；没试用时说自动续订、可取消。下面是使用条款和隐私政策
    private func finePrint(_ product: Product) -> some View {
        let price = Self.price(product)
        let renewal = if let trial = trialPeriods[product.id] {
            L10n.pick(zhHans: "\(trial)免费，之后 \(price)", zhHant: "\(trial)免費，之後 \(price)",
                      en: "\(trial) free, then \(price)")
        } else {
            L10n.pick(zhHans: "\(price)，自动续订，可随时取消", zhHant: "\(price)，自動續訂，可隨時取消",
                      en: "\(price), renews automatically. Cancel anytime.")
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
