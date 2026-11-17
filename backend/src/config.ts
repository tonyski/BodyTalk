// Node 入口（server.ts）和 Bun 入口（bun.ts）共用：从 process.env 组装后台，设备记录存在 JSON 文件里。
import { readFileSync } from "node:fs";
import { createApp } from "./app.ts";
import { ConfigError, configFromEnv } from "./settings.ts";
import { FileStore } from "./store.ts";

// 根证书从 https://www.apple.com/certificateauthority/private/ 下载（Apple App Attestation Root CA）
const rootCAFile = process.env.APP_ATTEST_ROOT_CA_FILE;
const rootCA = rootCAFile ? readFileSync(rootCAFile, "utf8") : "";

let settings: ReturnType<typeof configFromEnv>;
try {
  settings = configFromEnv(process.env, rootCA);
} catch (error) {
  if (!(error instanceof ConfigError)) throw error;
  console.error(error.message);
  process.exit(1);
}
for (const warning of settings.warnings) console.warn(warning);

export const app = createApp({
  config: settings.config,
  store: await FileStore.open(process.env.DATA_FILE ?? "./data/devices.json"),
});

export const port = Number(process.env.PORT ?? 8787);
