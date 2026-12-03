# 偶人后台

只做四件事：确认请求来自真实设备上的本 App、认订阅、按设备限额、带上 DeepSeek Key 转发并流式返回。DeepSeek Key 只在这里，不进 App。

没有账号，不用登录。后台只存一个匿名的设备标识（App Attest 的密钥标识和公钥）、会员到期时间和当日用量。不存健康摘要，不存对话内容，日志里只有方法、路径和状态码。

## 接口

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/attest/challenge` | 取一个一次性挑战（5 分钟内有效，用过即废） |
| POST | `/attest/register` | 新设备注册：`{keyId, attestation, challenge}`，验证后返回 `{token}` |
| POST | `/attest/session` | 已注册的设备换新令牌：`{keyId, assertion, challenge}`，返回 `{token}`；后台不认识这台设备时返回 404 |
| POST | `/subscription` | 带 `Authorization: Bearer <token>`；`{transaction}` 是 StoreKit 2 的 `jwsRepresentation`，验证通过后记下会员到期时间，返回 `{pro, until}` |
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

只卖一样东西：问问偶人（含 AI 排课）每天能问的次数。没有账号，会员记在设备上：

- App 启动时、买完时、续费后，把 `Transaction.currentEntitlements` 里的凭证发到 `/subscription`。
- 后台验证凭证：证书链追溯到 Apple Root CA - G3（`APPLE_ROOT_CA_G3`）、叶子和中间证书带 App Store 的标记扩展、ES256 签名、Bundle ID（默认取 `APP_ATTEST_APP_ID` 里 TeamID 后面那段，也可以用 `APP_BUNDLE_ID` 单独指定）、是自动续期订阅、没有被撤销。正式环境和沙盒（TestFlight）的凭证都接受；Xcode 本地 StoreKit 测试的凭证只在 `ALLOW_DEV_ATTEST=1` 时接受。
- 通过后记下到期时间，只往后延。到期时间一过就回到免费额度。
- 没接 App Store 服务器通知：退款要到原定的到期时间才失效，最多晚一个计费周期。
- 重装、换机后点「恢复购买」或者正常启动，App 会把凭证重新报给新的设备记录。

## 限额

每台设备每天（按北京时间零点重置），超限返回 429，响应里的 `pro` 说明这台设备当时是不是会员：

| 项 | 免费 | 会员 | 说明 |
|---|---|---|---|
| 提问次数 `DAILY_CHAT_LIMIT` / `DAILY_CHAT_LIMIT_PRO` | 5 | 200 | 请求头 `X-BodyTalk-Purpose: chat`（含问问偶人与原地 AI 排课）。会员对外写「不限次」，200 只防脚本刷接口 |
| 后续轮次 | 60 | 600 | `chat-followup`：查完本地数据后的请求和问题选项，不占提问次数；按「提问次数和 20 取大的 × 3」 |
| 其他请求 `DAILY_SYSTEM_LIMIT` | 20 | 20 | 天气文案、周日来信 |
| token 预算 `DAILY_TOKENS_PER_DEVICE` / `DAILY_TOKENS_PER_DEVICE_PRO` | 150000 | 400000 | 输入 + 输出，按 DeepSeek 返回的实际用量累计；超了只拦提问和排课，天气文案和周日来信照常 |

所有设备合计：

| 项 | 默认 | 说明 |
|---|---|---|
| 全局 token 预算 `DAILY_TOKENS_GLOBAL` | 5000000 | 总闸。用完后当天所有请求返回 503 |
| 新设备数 `DAILY_NEW_DEVICES` | 500 | 用完后当天新设备注册返回 503，老设备不受影响 |

token 记账以上游响应里的 `usage.total_tokens` 为准（流式时在最后一个数据块里）。拿不到用量时（连接中断等），按“请求体长度的一半 + 单次回答上限”估算，宁可多记。预算在请求前检查，所以最后一次请求可能略微超出预算。

全局预算怎么定：按 DeepSeek 的单价把你愿意承受的每日最高花费换算成 token 数。默认的 500 万是一个占位值，上线前要按实际价格重新算。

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
- **页面**：`deploy/site/` 作为静态资源上传，首页 `/`、`/privacy`、`/support` 直接由 Cloudflare 提供，不经过 Worker。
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

**国内访问**：`*.workers.dev` 在国内经常连不上。正式使用要绑定自有域名（Cloudflare 控制台里 Worker 的「域和路由」），而且 Cloudflare 免费版在国内没有节点，延迟比国内云服务器高。

### 现在的线上部署

`https://bodytalk.twomoro.com`，Cloudflare Workers（`bodytalk-backend`），域名在 Cloudflare 托管，作为 Worker 的自定义域名绑定（`wrangler.toml` 的 `routes`）。`workers.dev` 地址已关闭。

更新代码：`npm run deploy`。看日志：`npx wrangler tail`。

隐私政策 `https://bodytalk.twomoro.com/privacy` 和技术支持页面来自 `deploy/site/`。改完仓库根目录的 `PRIVACY.md` 或 `SUPPORT.md` 后，运行 `python3 deploy/build-site.py` 重新生成，再 `npm run deploy`。

## 没有验证过的部分

- **真机的 App Attest**：验证逻辑按 Apple 文档实现，测试用的是自己搭的证书链和按文档拼出来的数据。认证数据的字节布局、签名的具体算法还没有用真机产生的数据跑过，第一次接真机时要重点看这里。
- **真实的 DeepSeek 接口**：包括 `usage` 字段在流式响应里的实际位置。
