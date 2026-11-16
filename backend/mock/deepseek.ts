// 本地开发用的假 DeepSeek：按 OpenAI 兼容格式回固定内容，用来在没有 Key 的情况下
// 跑通 App 的三类调用（天气文案 JSON、问问身体的流式 + 工具调用、周日来信）。
// 它只模拟格式，不代表真实模型的回答质量。
import { createServer } from "node:http";

const port = Number(process.env.MOCK_PORT ?? 8788);

interface Message {
  role: string;
  content?: string | null;
}

const sse = (delta: unknown, finish: string | null = null) =>
  `data: ${JSON.stringify({ choices: [{ index: 0, delta, finish_reason: finish }] })}\n\n`;

createServer(async (req, res) => {
  if (req.method !== "POST" || !req.url?.endsWith("/chat/completions")) {
    res.writeHead(404).end();
    return;
  }
  let raw = "";
  for await (const chunk of req) raw += chunk;
  const body = JSON.parse(raw) as {
    stream?: boolean;
    messages: Message[];
    tools?: unknown[];
    response_format?: { type: string };
  };
  const last = body.messages.at(-1);
  console.log(`mock: stream=${Boolean(body.stream)} tools=${Boolean(body.tools)} last=${last?.role}`);

  if (!body.stream) {
    const content =
      body.response_format?.type === "json_object"
        ? JSON.stringify({
            headline: "（模拟）你睡得不错，HRV 也回来了，今天可以放开练。",
            action: "（模拟）跑一组间歇",
            reasons: ["（模拟）HRV 3 日均值高于基线", "（模拟）昨晚睡眠比平时长"],
          })
        : "（模拟来信）这周我一直跟着你。\n\n你有几天恢复得很好，值得表扬。\n\n提醒一句：周末别熬夜。\n\n—— 偶人";
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ choices: [{ index: 0, message: { role: "assistant", content }, finish_reason: "stop" }] }));
    return;
  }

  res.writeHead(200, { "content-type": "text/event-stream" });
  const pause = () => new Promise((resolve) => setTimeout(resolve, 60));

  const asksForPlan = last?.role === "user" && /排|安排/.test(String(last.content));
  if (asksForPlan && body.tools) {
    // 排计划：先记住目标，再存一份从今天开始的 7 天安排（日期取系统提示词里的「今天是」）
    const system = String(body.messages[0]?.content ?? "");
    const today = /今天是 (\d{4}-\d{2}-\d{2})/.exec(system)?.[1] ?? new Date().toISOString().slice(0, 10);
    const day = (offset: number) => {
      const d = new Date(`${today}T00:00:00Z`);
      d.setUTCDate(d.getUTCDate() + offset);
      return d.toISOString().slice(0, 10);
    };
    const week = [
      ["间歇跑", 40, "hard"], ["休息", 0, "rest"], ["轻松跑", 30, "easy"], ["节奏跑", 40, "hard"],
      ["休息", 0, "rest"], ["长距离慢跑", 60, "moderate"], ["轻松跑", 30, "easy"],
    ].map(([title, minutes, intensity], i) => ({ date: day(i), title, intensity, ...(minutes ? { minutes } : {}) }));
    const calls = [
      { name: "remember", arguments: JSON.stringify({ goal: "备赛半马", days_per_week: 5 }) },
      { name: "save_week_plan", arguments: JSON.stringify({ days: week }) },
    ];
    calls.forEach((call, index) =>
      res.write(sse({ role: "assistant", content: "", tool_calls: [{ index, id: `call_mock_${index}`, type: "function", function: call }] })));
    res.write(sse({}, "tool_calls"));
  } else if (last?.role === "user" && body.tools) {
    // 第一轮：要求调用工具，参数故意拆成几段，模拟真实的增量
    res.write(sse({ role: "assistant", content: "", tool_calls: [{ index: 0, id: "call_mock_1", type: "function", function: { name: "get_sleep", arguments: "" } }] }));
    await pause();
    res.write(sse({ tool_calls: [{ index: 0, function: { arguments: '{"da' } }] }));
    await pause();
    res.write(sse({ tool_calls: [{ index: 0, function: { arguments: 'ys": 7}' } }] }));
    res.write(sse({}, "tool_calls"));
  } else {
    // 第二轮：拿到工具结果后分段回答
    const toolResult = last?.role === "tool" ? String(last.content) : "";
    const average = /"average_hours":([\d.]+)/.exec(toolResult)?.[1];
    const saved = /"saved":true,"days"|"days":\d+,"saved":true/.test(toolResult);
    const answer = saved
      ? "（模拟）按你最近的训练排好了，存进了本周安排。之后每天我按身体天气调：阵雨降成轻松，雷雨改休息。"
      : average
        ? `（模拟）我查了你最近 7 晚的睡眠，平均 ${average} 小时。今天先别上强度。`
        : "（模拟）按今天的摘要看，照常练就行。";
    for (const piece of answer.match(/.{1,6}/gu) ?? []) {
      res.write(sse({ content: piece }));
      await pause();
    }
    res.write(sse({}, "stop"));
  }
  res.write("data: [DONE]\n\n");
  res.end();
}).listen(port, () => console.log(`假 DeepSeek 监听 :${port}`));
