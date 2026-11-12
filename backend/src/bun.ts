// Bun 入口：Bun.serve 原生就是 Request → Response，直接交给 app。
import { app, port } from "./config.ts";

// 只声明用到的部分，省得为类型检查装 @types/bun
declare const Bun: {
  serve(options: { port: number; hostname: string; idleTimeout: number; fetch(request: Request): Promise<Response> }): unknown;
};

Bun.serve({
  port,
  // 部署时设 HOST=127.0.0.1，只让前面的 Caddy 访问
  hostname: process.env.HOST ?? "0.0.0.0",
  // 默认 10 秒没数据就断开；AI 流式回答中途可能停顿较久，放到最大值
  idleTimeout: 255,
  async fetch(request) {
    const response = await app(request);
    // 只记方法、路径和状态码；不记请求正文
    console.log(`${request.method} ${new URL(request.url).pathname} ${response.status}`);
    return response;
  },
});
console.log(`bodytalk-backend (bun) 监听 :${port}`);
