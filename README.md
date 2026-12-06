# 偶人（BodyTalk）

把 Apple 健康里的数字翻译成一句人话，每天只回答一个问题：**今天我的身体适合做什么？**

工程名 BodyTalk，App 显示名「偶人」。角色形象是原创的，不使用任何游戏的美术素材。

## 怎么跑

需要 Xcode 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。`.xcodeproj` 和各 target 的 `Info.plist` 都由 `project.yml` 生成，不进版本管理；要改 Info.plist 里的项，改 `project.yml`。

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
| `BodyTalk/AI/` | `AIProvider` 协议、`ChatProvider`（经自建后台转发）、提示词、本地模板、工具执行 |
| `BodyTalk/Features/` | 今天、问问偶人、记录（阶段判断、身体节奏曲线、规律、值得回看的日子、全部记录）、训练（本周安排、训练偏好、补记与复盘）、周日来信、呼吸、设置、引导页 |
| `BodyTalkWidgets/` | 锁屏和桌面小组件；同一份代码也编译成 Apple Watch 的表盘复杂功能 |
| `BodyTalkWatch/` | Apple Watch App：执行今天的建议、离线计时、触觉呼吸；可选择并授权在「健康」中记录正式训练 |
| `backend/` | 转发后台（TypeScript，零运行时依赖），见 `backend/README.md` |
| `Tools/` | App 图标生成脚本 |

## 核心约定

- **数字本地算，AI 只说人话。** 天气等级由 `WeatherEngine` 在手机上判定，模型改不了结论。
- **原始健康数据不离开 iPhone。** 发给 AI 的只有聚合后的摘要，且必须先取得用户同意；「问问偶人」里每次回答上方会标出这次查了哪些数据。
- **没有 AI 也能用。** 没同意、没网、接口报错时，一句话和周日来信都回落到本地模板。
- **阈值集中在 `WeatherConfig`。** 调规则只改这一处。
- **本周安排听天气的。** 安排可在「训练」页原地由 AI 生成或调整（失败自动回落本地模板 `PlanTemplate`），也可在「问问偶人」里让偶人排（同样计 AI 排课次数）；每天按身体天气怎么调由 `PlanAdjuster` 本地决定（阵雨降成轻松，雷雨改休息），模型改不了。练没练先看「健康」：当天训练够计划时长的一半（没有计划时长时 15 分钟）算练完；没戴表练的、或者「健康」把散步算成了训练，在首页长按建议（或在「训练」里点按/长按那一天）切换练没练，自己标的优先（`TrainingDone`）。
- **体感与追问保持克制和先后关系。** 偶人气泡只留 3 个清晰互斥态（每日一问 / 瞬态轻回应 / 稳态今日正文），不再塞推送提示、教程或自动轮播队列。选「累」才追问「怎么了？」（生病/肌肉酸/生理期/熬夜/心情不好）；若今天已有激活的近期状态，首次选「累」跳过重复追问。激活的近期状态以一块小路牌插在首页偶人脚边（如「养病中」），点它偶人会问「好点没」，好了就从当天起结束；右上角「体感」只说今天。连着 3 天点「先不说」、期间没说过体感的，之后不再每天在气泡里问（问题会盖住当天那句话），说一次体感就恢复。心情低落仍不外显，只影响语气、当天不上高强度并给 1 分钟呼吸练习。
- **首日即见 30 天趋势。** 首次读到「健康」数据时自动回填近 30 天天气与训练摘要（只做一次，之后每次刷新只看近 7 天），所有个人健康摘要和信件均只保存在本机。
- **对话里不能打字。** 「问问偶人」只给 AI 按当天身体出的问题选项，用户点选。流露出绝望、伤害自己念头时怎么回应，写在提示词的安全规则里（12356 心理援助热线，上线前核对）。
- **训练偏好独立点选，不混进系统设置。** 常练类型、目标、伤病限制是长期偏好，在训练页顶栏「偏好」里全点选修改；一周练几天和这周想练什么在「安排这周」里选（这周的选择不覆盖已设过的长期偏好）。「最近这阵子」（生病、肌肉酸……）在首页答「累」后的追问里说，到期自动失效。这些信息会同步用于首页文案、周计划与周日来信。
- **免费排这周，会员随状态改。** 身体天气、按天气降轻当天强度（本地 `PlanAdjuster`）、周日来信、不用 AI 的排课都免费；每周还有 1 次免费 AI 排课或调整，问问偶人每天 5 次（都按用户本地的零点和周一重置）。会员多的是：周中随时让偶人重排、练完排下一练、问问偶人不用省着问。付费墙只写会员多出来的东西，别把人人都有的本地调整写成会员权益。
- **没有穿戴设备也能用。** HRV 基线不足 14 天时走「简化判定」：用户每天说一句体感（精神 / 一般 / 累），再加上睡眠和训练出天气，详情页「为什么」里标明是按体感定的。有 HRV 时，体感「累」算一项偏离。界面按近 30 天读到过什么分三档（`DataProfile`：戴表 / 只有手机 / 什么都没有）：从来没有过的数据不占位、不提示；「缺什么」和戴表建议只在头 3 天的问体感页和设置里的「健康数据」说。步数只显示和写信，不参与判定。

## AI 走哪条路

| 情况 | 通道 |
|---|---|
| `BackendBaseURL` 已配置 | 走自建后台。后台用 App Attest 认设备，不需要登录 |
| 其他 | 不调 AI，用本地模板 |

`BackendBaseURL` 在 `project.yml` 里；正式版只接受 https。偶人没有账号：后台按设备限额，设备身份由 App Attest 证明（见 `backend/README.md`）。

## 调试用的启动参数（仅 Debug）

| 参数 | 作用 |
|---|---|
| `-debug.demoScenario sunny\|cloudy\|showers\|storm\|accumulating` | 用演示数据看各种天气 |
| `-debug.demoScenario phoneOnly\|noData` | 看没戴表的人：只有手机（步数和几次训练）、什么都读不到。换场景前先删掉 App，演示记录不会自动清 |
| `-debug.hour 22` | 看 21 点以后的建议动作（换成今晚能做的事） |
| `-debug.backendURL http://localhost:8787 -ai.consent granted` | 走本机的后台（`cd backend && npm run dev`；没有 Key 时再开 `npm run mock` 当假上游） |
| （手表）`-debug.sample sunny\|cloudy\|showers\|storm\|none` | 不连 iPhone，用示例数据看手表界面 |

## 还没在真实环境验证过的部分

以下代码都已写完并能编译，但只在模拟器的演示数据或本地假上游上跑过：

- HealthKit 真实数据读取、后台更新（Background Delivery）
- 经后台转发的真实 DeepSeek 调用（早期直连验证过：模型 ID、关闭思考、JSON 输出、流式工具调用的格式都对得上）
- 真机上的 App Attest（模拟器不支持，只走过后台的免验证通道）
- 早安推送的实际送达、推送上的体感按钮（解锁后在后台记下并重算）、小组件在锁屏上的显示
- Apple Watch 离线保存后回传、表盘复杂功能、放下手腕后的呼吸触感、HealthKit 正式训练及后台恢复需要配对真机验证

## 图标

改了偶人的造型后重新生成：

```bash
./Tools/make-icon.sh
```
