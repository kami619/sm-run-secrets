#!/usr/bin/env python3
"""Build static HTML for GitHub Pages from site/article.md."""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SITE = ROOT / "site"
DOCS = ROOT / "docs"


def strip_front_matter(text: str) -> str:
    if text.startswith("---"):
        end = text.find("\n---", 3)
        if end != -1:
            return text[end + 4 :].lstrip("\n")
    return text


def mermaid_to_div(md: str) -> str:
    pattern = re.compile(r"```mermaid\n(.*?)```", re.DOTALL)

    def repl(match: re.Match[str]) -> str:
        return f'<div class="mermaid">\n{match.group(1).strip()}\n</div>'

    return pattern.sub(repl, md)


def markdown_to_html(md: str) -> str:
    try:
        import markdown
    except ImportError as exc:
        print("Install build deps: pip install -r requirements-build.txt", file=sys.stderr)
        raise SystemExit(1) from exc

    return markdown.markdown(
        md,
        extensions=["tables", "fenced_code", "smarty", "toc", "sane_lists"],
        output_format="html5",
    )


def wrap_document(body: str) -> str:
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <meta name="description" content="Bitwarden Secrets Manager, keyring bootstrap, and sm-run: honest credential delivery for coding agents on Linux." />
  <title>Secrets for coding agents without safety theatre</title>
  <link rel="stylesheet" href="assets/style.css" />
  <link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><text y='.9em' font-size='90'>🔐</text></svg>" />
</head>
<body>
  <header class="site-header">
    <div class="wrap">
      <p class="eyebrow">Credential delivery</p>
      <h1>Secrets for coding agents without safety theatre</h1>
      <p class="lede">Bitwarden SM · GNOME Keyring · <code>sm-run</code></p>
    </div>
  </header>
  <main class="wrap article">
    {body}
  </main>
  <footer class="site-footer">
    <div class="wrap">
      <p>Static site — <a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a></p>
    </div>
  </footer>
  <script type="module">
    import mermaid from 'https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.esm.min.mjs';
    mermaid.initialize({{ startOnLoad: true, theme: 'neutral' }});
  </script>
</body>
</html>
"""


def ensure_support_files() -> None:
    sm = DOCS / "files" / "sm-run.sh"
    dbg = DOCS / "files" / "debug_env_persistence.sh"
    if not sm.exists():
        raise SystemExit(f"Missing {sm}")
    if not dbg.exists():
        raise SystemExit(f"Missing {dbg}")


def main() -> None:
    article = SITE / "article.md"
    if not article.exists():
        raise SystemExit(f"Missing {article}")

    ensure_support_files()
    md = strip_front_matter(article.read_text(encoding="utf-8"))
    md = mermaid_to_div(md)
    body = markdown_to_html(md)

    (DOCS / "assets").mkdir(parents=True, exist_ok=True)
    (DOCS / "index.html").write_text(wrap_document(body), encoding="utf-8")
    print(f"Wrote {DOCS / 'index.html'}")


if __name__ == "__main__":
    main()