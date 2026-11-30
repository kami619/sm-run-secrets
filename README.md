# OpenCode credential delivery with Bitwarden Secrets Manager

Static guide for launching [OpenCode](https://opencode.ai) through a thin wrapper so `OPENAI_API_KEY` is injected only into that process. Uses **Bitwarden Secrets Manager**, **GNOME Keyring**, and [`sm-run`](docs/files/sm-run.sh).

## Read online

GitHub Pages: **https://kami619.github.io/sm-run-secrets/**

On push to `main`, [.github/workflows/pages.yml](.github/workflows/pages.yml) builds `site/article.md` and deploys `docs/`. In repo **Settings → Pages**, set **Source** to **GitHub Actions** (one-time).

## Build the site locally

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-build.txt
python3 scripts/build_site.py
# open docs/index.html
```

CI deploys the built [`docs/`](docs/) tree; committed `docs/index.html` is optional but kept for local preview.

## Contents (published)

| Path | Description |
|------|-------------|
| [`site/article.md`](site/article.md) | Markdown source (generic, no org IDs) |
| [`docs/index.html`](docs/index.html) | Built article |
| [`docs/files/sm-run.sh`](docs/files/sm-run.sh) | Launcher script |
| [`docs/files/debug_env_persistence.sh`](docs/files/debug_env_persistence.sh) | Migration diagnostic (masked) |

## License

Article and scripts: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).