# 偶人（BodyTalk）

iOS + Apple Watch App，App 显示名「偶人」。目录、产品约定和调试参数见 README.md。

## 常用命令
- 生成工程：`xcodegen generate`（.xcodeproj 和 Info.plist 不进 git，配置改 project.yml）
- iOS 测试：`xcodebuild test -project BodyTalk.xcodeproj -scheme BodyTalk -destination 'platform=iOS Simulator,name=iPhone 17'`
- 后台：`cd backend && npm test && npm run typecheck`

## 工作方式
- 用简体中文回复，提交信息也用中文。
- 只改点名的问题；范围不清先问，设计上的取舍只报告不动手。
- 文案改动要同步简体、繁体、英文三种语言。

## 设计方向
- 只做 iPhone、浅色模式。
- 用产品和设计的判断做，不按字面照做；保持现有风格，克制、简洁。
- 改完界面在模拟器截图，看过好不好看再交付。
