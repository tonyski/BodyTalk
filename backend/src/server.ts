// Node HTTP 入口。业务逻辑在 app.ts 里，是标准的 Request → Response，
// 换到云函数时只需要换这一层适配。
import { createServer } from "node:http";
import { Readable } from "node:stream";
import { app, port } from "./config.ts";

createServer(async (req, res) => {
  const controller = new AbortController();
  res.on("close", () => controller.abort());

  const hasBody = req.method !== "GET" && req.method !== "HEAD";
  let request: Request;
  try {
    request = new Request(new URL(req.url ?? "/", `http://${req.headers.host ?? "localhost"}`), {
      method: req.method,
      headers: Object.entries(req.headers).flatMap(([key, value]) =>
        value === undefined ? [] : [[key, Array.isArray(value) ? value.join(", ") : value] as [string, string]],
      ),
      body: hasBody ? (Readable.toWeb(req) as ReadableStream) : undefined,
      duplex: "half",
      signal: controller.signal,
    } as RequestInit);
  } catch {
    // 畸形的 URL 或请求头：回 400，而不是让未捕获的异常把进程带走
    res.writeHead(400).end();
    return;
  }

  const response = await app(request);
  res.writeHead(response.status, Object.fromEntries(response.headers));
  if (response.body) {
    try {
      for await (const chunk of response.body) res.write(chunk);
    } catch {
      // 客户端断开或上游中断
    }
  }
  res.end();
  // 只记方法、路径和状态码；不记请求正文
  console.log(`${req.method} ${new URL(request.url).pathname} ${response.status}`);
}).listen(port, () => console.log(`bodytalk-backend 监听 :${port}`));
