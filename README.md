# 偶人（BodyTalk）

把 Apple 健康里的数字翻译成一句人话，每天只回答一个问题：**今天我的身体适合做什么？**

工程名 BodyTalk，App 显示名「偶人」。角色形象是原创的，不使用任何游戏的美术素材。

## 怎么跑

需要 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。`.xcodeproj` 由 `project.yml` 生成，不进版本管理。

```bash
xcodegen generate && open BodyTalk.xcodeproj
```

真机运行要在 Xcode 里给四个 target（`BodyTalk`、`BodyTalkWidgets`、`BodyTalkWatch`、`BodyTalkWatchWidgets`）选开发团队。App Group（`group.com.bodytalk.app`）和 Bundle ID 如果和你的账号冲突，在 `project.yml` 和 `Shared/SharedStore.swift` 里一起改。

单元测试：

```bash
xcodebuild test -project BodyTalk.xcodeproj -scheme BodyTalk -destination 'platform=iOS Simulator,name=iPhone 17'
```

## 目录

| 目录 | 内容 |
|---|---|
| `Shared/` | 数据模型、基线计算、`WeatherEngine`（纯函数）、本地存储、偶人角色。App、小组件、测试共用 |
| `BodyTalk/Health/` | HealthKit 封装、演示数据、`TodayPipeline`（读数据 → 算天气 → 存历史） |
| `BodyTalk/AI/` | `AIProvider` 协议、`ChatProvider`（直连 / 走后台共用）、提示词、本地模板、工具执行 |
| `BodyTalk/Features/` | 今天、问问偶人、这一周（安排、周日来信）、呼吸、设置、引导页 |
| `BodyTalkWidgets/` | 锁屏和桌面小组件；同一份代码也编译成 Apple Watch 的表盘复杂功能 |
| `BodyTalkWatch/` | Apple Watch App，只做展示：今天的天气、偶人的一句话、建议动作。数据由 iPhone 算好后同步过来 |
| `backend/` | 转发后台（TypeScript，零运行时依赖），见 `backend/README.md` |
| `Tools/` | App 图标生成脚本 |

## 核心约定

- **数字本地算，AI 只说人话。** 天气等级由 `WeatherEngine` 在手机上判定，模型改不了结论。
- **原始健康数据不离开 iPhone。** 发给 AI 的只有聚合后的摘要，且必须先取得用户同意；「问问偶人」里每次回答上方会标出这次查了哪些数据。
- **没有 AI 也能用。** 没同意、没网、接口报错时，一句话和周日来信都回落到本地模板。
- **阈值集中在 `WeatherConfig`。** 调规则只改这一处。
- **本周安排听天气的。** 安排由 AI 在「问问偶人」里排好、调 `save_week_plan` 存到本地；没有 AI 时按一周几天用本地模板（`PlanTemplate`）排一份；每天按身体天气怎么调由 `PlanAdjuster` 本地决定（阵雨降成轻松，雷雨改休息），模型改不了。练没练从「健康」的训练记录里对，不用手动打卡。
- **体感和心情由偶人来问。** 有数据时，偶人在气泡里问「今天身体感觉怎么样」（精神 / 一般 / 累，可附带「心情也不太好」，也可以先不说）；答完显示在天气右边的「体感」，点它再改。心情只记下、不在首页显示：它不改天气，只影响偶人的语气、当天不上高强度，并给一个 1 分钟呼吸练习（本地，不调 AI）。
- **危机兜底不交给模型。** 对话里出现明显的自伤、轻生说法时，`CrisisGuard` 直接给本地写死的回应和心理援助热线（12356，上线前核对），这条消息不发给 AI。
- **偶人记得的事只记用户亲口说的。** 目标、每周天数、伤病限制由 AI 调 `remember` 记下，存在本机，设置里能看能改。
- **判得准不准由用户说。** 详情页可以点「准 / 不太准」，存在本地历史里（`DayRecord.feedback`），Debug 的内部测试页汇总，调 `WeatherConfig` 时参考。
- **没有穿戴设备也能用。** HRV 基线不足 14 天时走「简化判定」：用户每天说一句体感（精神 / 一般 / 累），再加上睡眠和训练出天气，详情页「为什么」里标明是按体感定的。有 HRV 时，体感「累」算一项偏离。

## AI 走哪条路

| 构建 | 通道 |
|---|---|
| Debug，设置里填了 DeepSeek Key | 直连 DeepSeek |
| 任何构建，`BackendBaseURL` 已配置 | 走自建后台。后台用 App Attest 认设备，不需要登录 |
| 其他 | 不调 AI，用本地模板 |

`BackendBaseURL` 在 `project.yml` 里，默认留空；正式版只接受 https。偶人没有账号：后台按设备限额，设备身份由 App Attest 证明（见 `backend/README.md`）。

## 调试用的启动参数（仅 Debug）

| 参数 | 作用 |
|---|---|
| `-debug.demoScenario sunny\|cloudy\|showers\|storm\|accumulating` | 用演示数据看各种天气 |
| `-debug.hour 22` | 看 21 点以后的建议动作（换成今晚能做的事） |
| `-debug.deepSeekBaseURL http://localhost:8788 -debug.apiKey x -ai.consent granted` | 直连本地的假 DeepSeek（`cd backend && npm run mock`） |
| `-debug.backendURL http://localhost:8787 -ai.consent granted` | 走本机的后台（后台要开 `ALLOW_DEV_ATTEST=1`） |
| （手表）`-debug.sample sunny\|cloudy\|showers\|storm\|none` | 不连 iPhone，用示例数据看手表界面 |

## 还没在真实环境验证过的部分

以下代码都已写完并能编译，但只在模拟器的演示数据或本地假上游上跑过：

- HealthKit 真实数据读取、后台更新（Background Delivery）
- 经后台转发的真实 DeepSeek 调用（直连已验证：模型 ID、关闭思考、JSON 输出、流式工具调用的格式都对得上）
- 真机上的 App Attest（模拟器不支持，只走过后台的免验证通道）
- 早安推送的实际送达、小组件在锁屏上的显示
- iPhone 到 Apple Watch 的同步、表盘复杂功能（手表界面只用 `-debug.sample showers` 的示例数据在模拟器里看过）

## 图标

改了偶人的造型后重新生成：

```bash
./Tools/make-icon.sh
```
