# 对照截图工具（临时，看完删）

在仓库根目录跑：

```bash
tmp-shots/harness/run.sh tmp-shots/after
```

它会临时往 project.yml 插两个测试 target（跑完还原），用模拟器「BT Shots iPhone 17」中文、英文各跑一遍，图缩到宽 600。
App 只做浅色（UIUserInterfaceStyle = Light），所以不截深色。

| 编号 | 界面 | 怎么到 |
|---|---|---|
| a | 训练页顶部（这周还空着） | `-debug.demoScenario sunny -debug.race tenK`，点「训练」 |
| a2 | 训练页顶部（排好这周后） | f 里点「让偶人排这周」之后 |
| b | 比赛计划 RacePlanSheet | 点倒计时胶囊「10 公里 · 还有 9 周…」；能滚时另有 b2、b3 |
| c | 定比赛 RaceGoalSheet（从计划进） | 比赛计划里点「改」 |
| c2 | 定比赛 RaceGoalSheet（从偏好进） | 训练偏好里点「备赛」 |
| d-goal / d-general | 付费墙 | 宿主测试 PaywallShotTests：SKTestSession 加载 StoreKit/Products.storekit，pageSheet 弹 PaywallView(reason:)，整窗截图（演示模式不弹付费墙，所以不走 UI） |
| e | 想怎么调 AdjustChoiceSheet | 排好这周后点「调整」 |
| f / f2 | 安排这周 PlanBuilderSheet / 点「自定义」出输入框 | 点「开启这一周」 |
| h | 今天页路牌 | 今天页体感点「累」→「生理期」 |
| i | 长按「改成没练」 | 换 `-debug.demoScenario storm` 重开；「⋯」→记一次训练→记好了；长按「今天」那一行 |
| j | 训练偏好 TrainingView（备赛脚注） | 训练页右上「偏好」 |

g（「为什么」里经前那句）演示数据没有经期记录，触发不了，没截。
