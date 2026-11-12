# 偶人后台

只做三件事：确认请求来自真实设备上的本 App、按设备限额、带上 DeepSeek Key 转发并流式返回。DeepSeek Key 只在这里，不进 App。

没有账号，不用登录。后台只存一个匿名的设备标识（App Attest 的密钥标识和公钥）和当日用量。不存健康摘要，不存对话内容，日志里只有方法、路径和状态码。

## 接口

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/attest/challenge` | 取一个一次性挑战（5 分钟内有效，用过即废） |
| POST | `/attest/register` | 新设备注册：`{keyId, attestation, challenge}`，验证后返回 `{token}` |
| POST | `/attest/session` | 已注册的设备换新令牌：`{keyId, assertion, challenge}`，返回 `{token}`；后台不认识这台设备时返回 404 |
| POST | `/chat` | 带 `Authorization: Bearer <token>`；请求体为 OpenAI 格式，后台注入模型和 Key、计数后流式转发 |
| DELETE | `/device` | 删除这台设备的记录 |
| GET | `/health` | 健康检查 |

后台只转发 `messages`、`stream`、`tools`、`response_format` 这几个字段；模型、token 上限由后台决定，思考模式强制关闭。

## 设备验证（App Attest）

App 第一次使用时生成一把设备密钥，由 Apple 出具证明。后台按 Apple 文档验证：证书链追溯到 Apple 的根证书、证明是针对后台刚发的挑战、是给这个 App 的、密钥是新的。通过后记下公钥，之后设备用这把密钥签名来换令牌，计数器防重放。

需要配置：

- `APP_ATTEST_APP_ID`：`<TeamID>.<BundleID>`。
- `APP_ATTEST_ROOT_CA_FILE`：Apple App Attestation Root CA 的 PEM 文件。从 Apple 的证书页面下载：<https://www.apple.com/certificateauthority/private/>。
- `APP_ATTEST_ENV`：`production` 只接受上架和 TestFlight 的 App；`development` 只接受 Xcode 直接装的开发版；`any` 都接受，只用于联调。

**重装 App 会得到一台“新设备”**，限额也随之重置。防这一点靠两道闸：每天新注册设备数上限（`DAILY_NEW_DEVICES`）和全局 token 预算。

## 限额

每台设备每天，超限返回 429：

| 项 | 默认 | 说明 |
|---|---|---|
| 提问次数 `DAILY_CHAT_LIMIT` | 30 | 请求头 `X-BodyTalk-Purpose: chat` |
| 后续轮次 | 提问次数 × 3 | `chat-followup`：同一次提问里模型查完本地数据后的请求，不占提问次数 |
| 其他请求 `DAILY_SYSTEM_LIMIT` | 20 | 天气文案、周日来信 |
| token 预算 `DAILY_TOKENS_PER_DEVICE` | 60000 | 输入 + 输出，按 DeepSeek 返回的实际用量累计 |

所有设备合计：

| 项 | 默认 | 说明 |
|---|---|---|
| 全局 token 预算 `DAILY_TOKENS_GLOBAL` | 5000000 | 总闸。用完后当天所有请求返回 503 |
| 新设备数 `DAILY_NEW_DEVICES` | 500 | 用完后当天新设备注册返回 503，老设备不受影响 |

token 记账以上游响应里的 `usage.total_tokens` 为准（流式时在最后一个数据块里）。拿不到用量时（连接中断等），按“请求体长度的一半 + 单次回答上限”估算，宁可多记。预算在请求前检查，所以最后一次请求可能略微超出预算。

全局预算怎么定：按 DeepSeek 的单价把你愿意承受的每日最高花费换算成 token 数。默认的 500 万是一个占位值，上线前要按实际价格重新算。

## 本地运行

需要 Node 22.18 以上（直接运行 TypeScript，不用编译）。没有运行时依赖。

```bash
cp .env.example .env
```

填好 `.env` 后：

```bash
npm run dev
```

测试（需要本机有 `openssl`，用来生成测试用的证书链）：

```bash
npm test
```

### 用模拟器联调

模拟器不支持 App Attest。联调时在 `.env` 里设 `ALLOW_DEV_ATTEST=1`，后台会接受 Debug 构建在模拟器里发来的免验证设备。这个开关在 `NODE_ENV=production` 时会让后台拒绝启动。

没有 DeepSeek Key 时，可以再起一个假的上游，把 `DEEPSEEK_BASE_URL` 指到 `http://localhost:8788`：

```bash
npm run mock
```

然后给 App 加启动参数 `-debug.backendURL http://localhost:8787 -ai.consent granted`。

## 部署

`src/app.ts` 是标准的 `Request → Response` 函数，`src/server.ts` 是 Node HTTP 适配层。

- **一台小机器或容器**：用进程管理器跑 `node src/server.ts`，前面放一层 HTTPS。App 的正式版只接受 https 地址。
- **云函数**：换掉 `server.ts` 这一层，把平台的请求转成 `Request` 交给 `createApp(...)` 返回的函数。平台要支持流式响应，否则「问问偶人」会等到全部生成完才返回。

**存储**：默认的 `FileStore` 把记录写在一个 JSON 文件里，只适合单实例且有持久磁盘的部署。一次性挑战也存在进程内存里。云函数或多实例部署时，要用数据库或 KV 实现 `src/store.ts` 里的 `Store` 接口，并把挑战也放进共享存储。

**区域**：用户在国内的话，国内云厂商延迟最低，但绑定自有域名需要 ICP 备案；香港区域可以免备案。

部署后，把地址填进 App 的 `project.yml`（`BackendBaseURL`），重新 `xcodegen generate`。

### 现在的线上部署

`https://bodytalk.twomoro.com`，腾讯云上海，域名已备案。Bun 运行 `src/bun.ts`，Caddy 自动签 HTTPS 并反代到 `127.0.0.1:8787`。配置文件在 `deploy/`：

| 文件 | 服务器上的位置 |
|---|---|
| `deploy/bodytalk.service` | `/etc/systemd/system/bodytalk.service` |
| `deploy/Caddyfile` | `/etc/caddy/Caddyfile` |

代码在 `/opt/bodytalk-backend`，`.env` 和 Apple 根证书也在这里，设备记录在 `data/`。更新代码（在 `backend/` 目录下运行）：

```bash
rsync -az --exclude node_modules --exclude .env --exclude data --exclude test --exclude mock --exclude '*.pem' ./ ztonyski:/opt/bodytalk-backend/
ssh ztonyski systemctl restart bodytalk
```

看日志：`ssh ztonyski journalctl -u bodytalk -f`。

隐私政策页面 `https://bodytalk.twomoro.com/privacy` 由 Caddy 直接提供，内容来自仓库根目录的 `PRIVACY.md`。改完 `PRIVACY.md` 后运行 `python3 deploy/build-site.py` 重新生成 `deploy/site/privacy.html`，再用上面的 rsync 同步（不用重启）。

国内服务器从 GitHub 下载很慢，Bun 是从 npmmirror 装的（`@oven/bun-linux-x64`）。

## 没有验证过的部分

- **真机的 App Attest**：验证逻辑按 Apple 文档实现，测试用的是自己搭的证书链和按文档拼出来的数据。认证数据的字节布局、签名的具体算法还没有用真机产生的数据跑过，第一次接真机时要重点看这里。
- **真实的 DeepSeek 接口**：包括 `usage` 字段在流式响应里的实际位置。
