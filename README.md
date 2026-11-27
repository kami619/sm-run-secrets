# Secrets for coding agents (without safety theatre)

Static guide and scripts for **Bitwarden Secrets Manager** + **GNOME Keyring** + [`sm-run`](docs/files/sm-run.sh) on Linux.

## Read online

GitHub Pages: **https://kami619.github.io/sm-run-secrets/** (after first Pages deploy)

## Build the site locally

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements-build.txt
python3 scripts/build_site.py
# open docs/index.html
```

GitHub Pages serves the [`docs/`](docs/) directory on the default branch.

## Contents (published)

| Path | Description |
|------|-------------|
| [`site/article.md`](site/article.md) | Markdown source (generic, no org IDs) |
| [`docs/index.html`](docs/index.html) | Built article |
| [`docs/files/sm-run.sh`](docs/files/sm-run.sh) | Launcher script |
| [`docs/files/debug_env_persistence.sh`](docs/files/debug_env_persistence.sh) | Migration diagnostic (masked) |

## License

Article and scripts: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).