#!/usr/bin/env python3
"""把仓库根目录的 PRIVACY.md、SUPPORT.md 转成公开网页 deploy/site/privacy.html、support.html。

只处理用到的写法：# / ## / ### 标题、段落、- 列表。写给自己看的 > 引用块（草稿说明）不会出现在网页上。
改完后运行：python3 backend/deploy/build-site.py，再在 backend/ 下 npm run deploy。
"""
import html
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SITE = Path(__file__).resolve().parent / "site"
PAGES = {"privacy.html": ROOT / "PRIVACY.md", "support.html": ROOT / "SUPPORT.md"}


def inline(text: str) -> str:
    return html.escape(text, quote=False)


def render(markdown: str) -> tuple[str, str]:
    title = "偶人"
    out: list[str] = []
    paragraph: list[str] = []
    in_list = False

    def flush() -> None:
        nonlocal in_list
        if paragraph:
            out.append(f"<p>{inline(' '.join(paragraph))}</p>")
            paragraph.clear()
        if in_list:
            out.append("</ul>")
            in_list = False

    for line in markdown.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith(">"):
            flush()
            continue
        if stripped.startswith("# "):
            flush()
            title = re.sub(r"[（(]草稿[)）]", "", stripped[2:]).strip()
            out.append(f"<h1>{inline(title)}</h1>")
        elif stripped.startswith("### "):
            flush()
            out.append(f"<h3>{inline(stripped[4:])}</h3>")
        elif stripped.startswith("## "):
            flush()
            out.append(f"<h2>{inline(stripped[3:])}</h2>")
        elif stripped.startswith("- "):
            if paragraph:
                out.append(f"<p>{inline(' '.join(paragraph))}</p>")
                paragraph.clear()
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{inline(stripped[2:])}</li>")
        else:
            paragraph.append(stripped)
    flush()
    return title, "\n".join(out)


PAGE = """<!doctype html>
<html lang="zh-Hans">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
  :root {{ color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --bg: #fbfbfd; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --fg: #f5f5f7; --muted: #a1a1a6; --bg: #111113; }} }}
  body {{ margin: 0; background: var(--bg); color: var(--fg);
         font: 17px/1.7 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif; }}
  main {{ max-width: 680px; margin: 0 auto; padding: 48px 20px 80px; }}
  h1 {{ font-size: 28px; line-height: 1.3; margin: 0 0 8px; }}
  h2 {{ font-size: 20px; margin: 36px 0 8px; }}
  h3 {{ font-size: 17px; margin: 24px 0 4px; }}
  p, li {{ color: var(--fg); }}
  h1 + p {{ color: var(--muted); font-size: 15px; }}
  ul {{ padding-left: 1.3em; }}
</style>
</head>
<body>
<main>
{body}
</main>
</body>
</html>
"""


def main() -> None:
    SITE.mkdir(parents=True, exist_ok=True)
    for name, source in PAGES.items():
        title, body = render(source.read_text(encoding="utf-8"))
        target = SITE / name
        target.write_text(PAGE.format(title=html.escape(title), body=body), encoding="utf-8")
        print(f"已生成 {target.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
