# 偶人后台

只做四件事：确认请求来自真实设备上的本 App、认订阅、按设备限额、带上 DeepSeek Key 转发并流式返回。DeepSeek Key 只在这里，不进 App。

没有账号。后台保存设备证明、订阅原始交易对应的权益、每日用量，以及免费 AI 排课体验的累计次数。

## 接口

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/attest/challenge` | 取一个一次性挑战（5 分钟内有效，用过即废） |
| POST | `/attest/register` | 新设备注册：`{keyId, attestation, challenge}`，验证后返回 `{token}` |
| POST | `/attest/session` | 已注册的设备换新令牌：`{keyId, assertion, challenge}`，返回 `{token}`；后台不认识这台设备时返回 404 |
| POST | `/subscription` | 关联 StoreKit 2 签名交易，返回权益与额度 |
| POST | `/subscription/notifications` | 接收 Apple App Store Server Notifications V2 |
| GET | `/usage` | 读取提问、排课的剩余额度和下次重置时间 |
| POST | `/chat` | 带 `Authorization: Bearer <token>`；请求体为 OpenAI 格式，后台注入模型和 Key、计数后流式转发 |
| DELETE | `/device` | 删除这台设备的记录 |
| GET | `/health` | 健康检查 |

后台只转发 `messages`、`stream`、`tools`、`response_format` 这几个字段；模型、token 上限由后台决定，思考模式强制关闭。

## 设备验证（App Attest）

App 第一次使用时生成一把设备密钥，由 Apple 出具证明。后台按 Apple 文档验证：证书链追溯到 Apple 的根证书、证明是针对后台刚发的挑战、是给这个 App 的、密钥是新的。通过后记下公钥，之后设备用这把密钥签名来换令牌，计数器防重放。

需要配置（都在 `wrangler.toml` 的 `[vars]` 里）：

- `APP_ATTEST_APP_ID`：`<TeamID>.<BundleID>`。
- `APP_ATTEST_ROOT_CA`：Apple App Attestation Root CA 的 PEM 文本。从 Apple 的证书页面下载：<https://www.apple.com/certificateauthority/private/>。
- `APP_ATTEST_ENV`：`production` 只接受上架和 TestFlight 的 App；`development` 只接受 Xcode 直接装的开发版；`any` 都接受，只用于联调。

**重装 App 会得到一台“新设备”**，限额也随之重置。防这一点靠两道闸：每天新注册设备数上限（`DAILY_NEW_DEVICES`）和全局 token 预算。

## 订阅

同一 `originalTransactionId` 的会员设备共享提问、排课和 token 额度。购买与恢复在后台确认后生效。旧设备记录在下一次成功上报凭证时迁移到共享权益，迁移前仍按原有到期时间计算。

- 在 App Store Connect 把月付和年付设在同一订阅群组、同一等级。
- 将正式环境的 V2 通知 URL 指向 `https://bodytalk.twomoro.com/subscription/notifications`。退款、撤销、续费、过期和账单宽限期会更新原交易的权益。
- 配置 `APPLE_IAP_ISSUER_ID`、`APPLE_IAP_KEY_ID` 和 `APPLE_IAP_PRIVATE_KEY` 后，后台在凭证同步时用 App Store Server API 查询当前订阅状态。用 Worker secret 保存私钥。
- TestFlight 和 App 审核的购买是 Sandbox 交易。正式后台设 `STOREKIT_ENV=Production,Sandbox`，两种都接受；普通用户发不出沙盒交易，沙盒会员也和正式会员分开记账（权益 ID 带环境前缀）。在 App Store Connect 把沙盒的 V2 通知 URL 也指向同一地址。只设 `Production` 时不接受沙盒购买。TestFlight 的 App Attest 环境仍是 production。
- Xcode 本地 StoreKit 测试在联调 Worker 打开 `ALLOW_DEV_ATTEST=1`，客户端使用 `-debug.backendURL http://localhost:8787`。

## 限额

每日额度在用户本地零点重置：App 每次请求带 `X-BodyTalk-UTC-Offset`（相对 UTC 的分钟数），后台记在设备上，20 小时内只认一次改动，来回改时区刷不出额外次数；没报过的老版本按北京时间。全局和单设备的 token 预算仍按北京时间的一天算。客户端通过 `GET /usage` 获取额度和重置时间（排课另有 `plansResetAt`：会员为次日，免费是一次性的 3 次、排课和调整共用、不重置，返回 `null`；`freePlansLimit`、`freeQuestionsLimit` 等是两档的上限，App 照着写文案），会员在各设备之间共用额度。

| 项 | 免费 | 会员 |
|---|---|---|
| 提问 | 每天 1 次，由 `DAILY_CHAT_LIMIT` 配置 | 每天 200 次（防滥用上限，App 里不写次数，写「想问就问」），由 `DAILY_CHAT_LIMIT_PRO` 配置 |
| 练完复盘 | 不占每天那 1 问，每天最多 3 次（防滥用上限，App 里写「一直免费」） | 单独计次，上限和提问一样（`DAILY_CHAT_LIMIT_PRO`），不占提问次数 |
| 没答完的那一问 | 当天可重问 2 次，不另算 | 同左 |
| AI 排课或调课 | 每台新设备一次性 3 次，排课和调整共用，不重置 | 每天 20 次（防滥用上限，App 里不写次数，写「想排就排」），可由 `DAILY_PLAN_LIMIT_PRO` 配置 |
| 问答工具续轮 | 一次提问最多 3 轮 | 一次提问最多 3 轮 |
| AI 周日来信 | 每天 20 次（防滥用上限），每周都由 AI 写 | 同左 |
| 天气文案 | 每天 20 次 | 每天 20 次 |

**没答完可以重问。** 提问首轮返回的 `X-BodyTalk-Turn` 令牌里带着这一问的根 id 和问题指纹。断网、中途关掉、答了个空时，App 再问同一个问题会带上 `X-BodyTalk-Retry: <那个令牌>`；后台只认本机、当天、同一个问题，不占每天的次数，每一问最多重问 2 次。

排课请求使用 `X-BodyTalk-Purpose: plan`，调整已有安排使用 `plan-adjust`（和排课共用次数：免费那一次性的 3 次，会员每天的次数；`GET /usage` 里的 `adjustsRemaining`、`freeAdjustsLimit` 为兼容旧版 App 保留，和排课的值相同；早先单独记的调整次数照样算进已用），练完复盘的第一问使用 `review`（单独计次，不占每天那一问），周日来信使用 `letter`（旧版 App 的来信仍走 `system`）。问答首轮返回短期续轮凭据，之后用 `tool-followup` 和 `X-BodyTalk-Turn` 继续。旧版 App 的问答请求仍可使用原接口。

Durable Object 在转发前将次数和保守 token 估算一起预留。流式响应结束后以实际用量结算，供应商明确拒绝时释放预留。跨日请求按发出日期结算。每日全局预算默认 500 万 token，其中默认 20% 为付费请求保留，可用 `DAILY_TOKENS_RESERVED_PRO` 调整。上线前按 TestFlight 的实际单次用量、峰值用量和模型扣费核定正式预算与额度。

## 本地运行

需要 Node 22.18 以上（测试和假上游直接运行 TypeScript，不用编译）。没有运行时依赖。

```bash
cp .dev.vars.example .dev.vars
```

填好 `.dev.vars` 后，用 wrangler 在本机跑 Worker（地址 `http://localhost:8787`）：

```bash
npm run dev
```

测试（需要本机有 `openssl`，用来生成测试用的证书链）：

```bash
npm test
```

### 用模拟器联调

模拟器不支持 App Attest。`.dev.vars.example` 里已经设了 `ALLOW_DEV_ATTEST=1`，后台会接受 Debug 构建在模拟器里发来的免验证设备。这个开关在 `NODE_ENV=production` 时会让后台拒绝启动。

没有 DeepSeek Key 时，可以再起一个假的上游（`.dev.vars.example` 里的 `DEEPSEEK_BASE_URL` 已经指向它）：

```bash
npm run mock
```

然后给 App 加启动参数 `-debug.backendURL http://localhost:8787 -ai.consent granted`。

## 部署

`src/app.ts` 是标准的 `Request → Response` 函数，`src/worker.ts` 是 Cloudflare Worker 的入口。部署后，把地址填进 App 的 `project.yml`（`BackendBaseURL`），重新 `xcodegen generate`。

### 部署到 Cloudflare Workers

入口是 `src/worker.ts`，配置在 `wrangler.toml`。

- **存储**：设备记录、当日用量和一次性挑战都放在一个 Durable Object（`StoreObject`，自带 SQLite）里。所有请求共用同一个实例，计数强一致，限额不会因为请求落到不同边缘节点而被绕过。实例放在亚太（`locationHint: "apac"`）。
- **页面**：`deploy/site/` 作为静态资源上传。首页、隐私和支持页面由 Cloudflare 直接提供，英语和繁体中文路径分别以 `/en/` 和 `/zh-Hant/` 开头。
- **配置**：不敏感的写在 `wrangler.toml` 的 `[vars]` 里，包括 Apple 根证书的 PEM 文本（公开证书）。两个密钥用 `wrangler secret` 设置。

第一次部署（在 `backend/` 目录下）：

```bash
npx wrangler login
```

```bash
npx wrangler secret put DEEPSEEK_API_KEY
```

```bash
npx wrangler secret put SESSION_SECRET
```

```bash
npm run deploy
```

`SESSION_SECRET` 换成新值时，已经发出去的会话令牌会失效，App 会自动用设备密钥换新令牌。之后改代码只需要 `npm run deploy`。看日志：`npx wrangler tail`。

**运营统计（可选）**：设了 `ADMIN_TOKEN`（至少 32 个字符）才有 `GET /admin/stats` 这个接口，不设就是 404。

```bash
npx wrangler secret put ADMIN_TOKEN
```

```bash
curl -s -H "Authorization: Bearer $ADMIN_TOKEN" "https://bodytalk.twomoro.com/admin/stats?days=30"
```

返回最近几天（默认 30，最多 400）每天的合计：新注册设备 `newDevices`、用过 AI 的设备 `aiDevices` 和其中的会员 `aiProDevices`、各用途请求次数 `requests`、各用途碰到次数上限被拦下的次数 `limitHits`；以及订阅概况 `subscriptions`（有效、累计、退款、每天新开始的，含免费试用）。日期按北京时间。逐台设备的明细照旧只留到第二天，删之前汇总进 `daily_stats` 表，汇总里不含设备标识。只有同意了 AI 的人才会连后台，所以这里看到的是「AI 用户」，全部用户的下载、留存和试用转化看 App Store Connect。

**国内访问**：`*.workers.dev` 在国内经常连不上。正式使用要绑定自有域名（Cloudflare 控制台里 Worker 的「域和路由」），而且 Cloudflare 免费版在国内没有节点，延迟比国内云服务器高。

### 现在的线上部署

`https://bodytalk.twomoro.com`，Cloudflare Workers（`bodytalk-backend`），域名在 Cloudflare 托管，作为 Worker 的自定义域名绑定（`wrangler.toml` 的 `routes`）。`workers.dev` 地址已关闭。

更新代码：`npm run deploy`。看日志：`npx wrangler tail`。

简中隐私与支持文档在仓库根目录的 `PRIVACY.md` 和 `SUPPORT.md`，其他语言的文档与三语首页文案在 `deploy/content/`。修改后运行 `python3 deploy/build-site.py` 重新生成静态页面，再运行 `npm run deploy`。

## 没有验证过的部分

- **真机的 App Attest**：验证逻辑按 Apple 文档实现，测试用的是自己搭的证书链和按文档拼出来的数据。认证数据的字节布局、签名的具体算法还没有用真机产生的数据跑过，第一次接真机时要重点看这里。
- **真实的 DeepSeek 接口**：包括 `usage` 字段在流式响应里的实际位置。
