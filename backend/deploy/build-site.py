#!/usr/bin/env python3
"""从首页文案和隐私、支持文档生成三语静态站点。

运行：python3 backend/deploy/build-site.py。
隐私、支持文档支持标题、段落和列表，忽略用于备注的引用块。
"""
import html
import json
import re
from pathlib import Path
from string import Template

DEPLOY = Path(__file__).resolve().parent
ROOT = DEPLOY.parents[1]
SITE = DEPLOY / "site"
CONTENT = DEPLOY / "content"
LANGUAGES = {
    "zh-Hans": ("/", "简体中文", "语言"),
    "zh-Hant": ("/zh-Hant/", "繁體中文", "語言"),
    "en": ("/en/", "English", "Language"),
}
SHOTS = ("1-sunny", "4-plan", "6-records")


def page_navigation(language: str, page: str) -> dict[str, str]:
    alternates = []
    links = []
    for code, (prefix, name, _) in LANGUAGES.items():
        url = prefix + page
        alternates.append(f'<link rel="alternate" hreflang="{code}" href="{url}">')
        current = ' aria-current="page"' if code == language else ""
        links.append(f'<a href="{url}" lang="{code}" hreflang="{code}"{current}>{name}</a>')
    label = LANGUAGES[language][2]
    return {
        "alternates": "\n".join(alternates),
        "language_switch": f'<nav class="languages" aria-label="{label}">{" ".join(links)}</nav>',
    }


def render(markdown: str) -> tuple[str, str]:
    title = "偶人"
    out: list[str] = []
    paragraph: list[str] = []
    in_list = False

    def flush() -> None:
        nonlocal in_list
        if paragraph:
            out.append(f"<p>{html.escape(' '.join(paragraph))}</p>")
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
            out.append(f"<h1>{html.escape(title)}</h1>")
        elif stripped.startswith("### "):
            flush()
            out.append(f"<h3>{html.escape(stripped[4:])}</h3>")
        elif stripped.startswith("## "):
            flush()
            out.append(f"<h2>{html.escape(stripped[3:])}</h2>")
        elif stripped.startswith("- "):
            if paragraph:
                out.append(f"<p>{inline(' '.join(paragraph))}</p>")
                paragraph.clear()
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{html.escape(stripped[2:])}</li>")
        else:
            paragraph.append(stripped)
    flush()
    return title, "\n".join(out)


PAGE = Template("""<!doctype html>
<html lang="$language">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
$alternates
<style>
  :root { color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --bg: #fbfbfd; }
  @media (prefers-color-scheme: dark) { :root { --fg: #f5f5f7; --muted: #a1a1a6; --bg: #111113; } }
  body { margin: 0; background: var(--bg); color: var(--fg);
         font: 17px/1.7 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }
  a { color: inherit; }
  .languages { display: flex; flex-wrap: wrap; gap: 8px 20px; margin-bottom: 24px; font-size: 14px; }
  .languages a[aria-current=page] { font-weight: 700; text-decoration: none; }
  main { max-width: 680px; margin: 0 auto; padding: 40px 20px 80px; }
  h1 { font-size: 28px; line-height: 1.3; margin: 0 0 8px; }
  h2 { font-size: 20px; margin: 36px 0 8px; }
  h3 { font-size: 17px; margin: 24px 0 4px; }
  h1 + p { color: var(--muted); font-size: 15px; }
  ul { padding-left: 1.3em; }
</style>
</head>
<body>
<main>
$language_switch
$body
</main>
</body>
</html>
""")


def render_home(template: Template, language: str, prefix: str, copy: dict) -> str:
    store = "https://apps.apple.com"
    if language == "zh-Hans":
        store += "/cn"
    return template.substitute(
        **{key: html.escape(value) for key, value in copy.items() if isinstance(value, str)},
        language=language,
        **page_navigation(language, ""),
        store_url=f"{store}/app/id6833844170",
        privacy_url=prefix + "privacy",
        support_url=prefix + "support",
        weather="".join(f"<span>{html.escape(item)}</span>" for item in copy["weather"]),
        shots="\n".join(
            f'    <img src="/img/{file}.jpg" alt="{html.escape(copy["shots"][index])}" loading="lazy">'
            for index, file in enumerate(SHOTS)
        ),
        features="\n".join(
            f'    <div class="feature"><h3>{html.escape(title)}</h3><p>{html.escape(body)}</p></div>'
            for title, body in copy["features"]
        ),
    )


def main() -> None:
    home = Template((DEPLOY / "home.html").read_text(encoding="utf-8"))
    copy = json.loads((CONTENT / "home.json").read_text(encoding="utf-8"))
    for language, (prefix, _, _) in LANGUAGES.items():
        target = SITE / prefix.strip("/")
        target.mkdir(parents=True, exist_ok=True)
        (target / "index.html").write_text(render_home(home, language, prefix, copy[language]), encoding="utf-8")
        for page in ("privacy", "support"):
            source = ROOT / f"{page.upper()}.md" if language == "zh-Hans" else CONTENT / language / f"{page}.md"
            title, body = render(source.read_text(encoding="utf-8"))
            if page == "support":
                body += f'\n<p><a href="{prefix}privacy">{html.escape(copy[language]["privacy"])}</a></p>'
            output = PAGE.substitute(language=language, title=html.escape(title), body=body,
                                     **page_navigation(language, page))
            (target / f"{page}.html").write_text(output, encoding="utf-8")


if __name__ == "__main__":
    main()
