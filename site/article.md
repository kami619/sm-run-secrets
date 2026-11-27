You deleted the `export JIRA_API_TOKEN=…` line from `~/.bashrc` three days ago. `printenv` still shows the token.

That failure mode is boring until you start running coding agents and IDEs that inherit your whole session. Putting API keys in shell profiles felt convenient. On a Linux desktop with GNOME it is also **sticky**: login-time exports get captured into `systemd --user` and passed through the session into every new terminal, long after the file on disk is clean.

The fix is not “use a password manager instead of bashrc” and call it a day. It is **credential delivery**: one bootstrap identity on the machine, secrets fetched at runtime, injected only into the processes that need them—and an honest list of what that does *not* protect.

This pattern uses **Bitwarden Secrets Manager (SM)**, the `bws` CLI, **GNOME Keyring** (or any `libsecret` keyring), and a single wrapper script called `sm-run`. It works for any tool that reads standard environment variables—IDEs, CLIs, or local agents. The same shape appears across Doppler, 1Password `op run`, HashiCorp Vault Agent, and cloud workload identity; we map those parallels below.

---

## What we are actually solving

| In scope | Out of scope (do not pretend otherwise) |
|----------|----------------------------------------|
| Stop long-lived API keys in shell profile and `systemd --user` session env | Stop malware running as **your** Unix user |
| One bootstrap credential on the laptop (machine-account token in keyring) | Per-app ACLs on a single-user workstation |
| Deliver chosen **project** secrets only to chosen child processes | Stop an **authorized** agent from using tokens you injected on purpose |
| Rotate in the vault; restart consumers | Laptop-side “rollback” artifacts |

**Safety theatre** is the gap between that table and what you practice daily: ritual `printenv` greps, moving keys to a “secure” vault while injecting the **entire project** into one IDE for a week, or treating the keyring as if only your launcher can read it (any process as you, while the keyring is unlocked, can call `secret-tool lookup`).

---

## The pattern in one picture

```mermaid
flowchart LR
  subgraph vault [Bitwarden SM]
    MA[Machine account token]
    P[Project secrets]
  end
  subgraph host [Linux laptop]
    KR[GNOME Keyring]
    SR[sm-run.sh]
    CHILD[IDE / agent / script]
  end
  MA -.->|store once| KR
  KR -->|lookup per launch| SR
  SR -->|bws run --no-inherit-env| CHILD
  P -->|fetch at runtime| SR
```

Three layers:

1. **Bootstrap** — SM machine-account access token (`0.…`), stored in the keyring, never in `~/.bashrc`.
2. **Scope** — An SM **project** (a bundle of secrets). `bws run` injects **all** secrets in that project into the child. Size projects as capability bundles, not junk drawers.
3. **Delivery** — `sm-run` → `bws run --no-inherit-env` → your command. Parent shell and siblings stay without app secrets; stale exports from an old bashrc migration do not merge into the child.

On `bws` 2.1.x, **project keys** (e.g. `JIRA_API_TOKEN`) appear in the child, while **`BWS_ACCESS_TOKEN` does not**—the CLI consumes the bootstrap token without handing it to the app.

---

## Why “child only” is not enough

Moving from bashrc to `bws run` fixes session-wide inheritance. It can **increase** blast radius if you point a long-lived agent IDE at a fat project: every secret in that project sits in process memory, in agent context, and in any subprocess that dumps the environment.

Containment that actually matters:

1. **No app secrets in profile, `environment.d`, or IDE dotfiles.**
2. **Split SM projects by trust zone** (e.g. `agents-dev` vs `break-glass-admin`).
3. **`--no-inherit-env`** so ghosts from `systemd --user` do not ride along.
4. **No `eval "$(bws secret get …)"`**—that puts secrets back in your interactive shell.
5. **Restart consumers after rotation** (`bws run` children keep old values until exit).
6. **Optional:** separate Linux user, VM, or remote ephemeral dev—when the agent is not fully trusted.

---

## One-time setup

### Install `bws` (Linux)

```bash
curl https://bws.bitwarden.com/install | sh
bws --version
```

Pin versions or verify checksums if supply-chain matters to you; on a personal dev laptop many teams accept the vendor install script after reviewing it once.

### Vault (Bitwarden admin)

1. Organization → **Secrets Manager** → **Machine accounts** → create e.g. `laptop-agents`.
2. Grant **Can read** on exactly the project that agent tools need.
3. Copy the access token (`0.…`).

### Keyring (once per laptop)

```bash
secret-tool store --label="bws laptop-agents" service bws account laptop-agents
# paste token when prompted
```

Use one `service` / `account` pair everywhere in scripts and docs—mixed names are a common silent break.

### Optional config (no secrets)

`~/.config/creds/sm.env` (mode `0600`):

```bash
BWS_KEYRING_ACCOUNT=laptop-agents
BWS_PROJECT_ID=<your-project-uuid>
```

### The launcher: `sm-run.sh`

Install to `~/.local/bin/sm-run` ([download a generic copy](files/sm-run.sh)):

```bash
#!/usr/bin/env bash
# sm-run.sh — run a command with Bitwarden SM project secrets (child only).
set -euo pipefail

BWS_KEYRING_SERVICE="${BWS_KEYRING_SERVICE:-bws}"
BWS_KEYRING_ACCOUNT="${BWS_KEYRING_ACCOUNT:-laptop-agents}"
BWS_PROJECT_ID="${BWS_PROJECT_ID:-}"
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/creds/sm.env"

[[ -f "$CONFIG" ]] && source "$CONFIG"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-id) BWS_PROJECT_ID="${2:?missing project id}"; shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done

[[ $# -ge 1 ]] || { echo "usage: sm-run [--project-id UUID] -- command [args...]" >&2; exit 2; }
[[ -n "$BWS_PROJECT_ID" ]] || { echo "sm-run: set BWS_PROJECT_ID in sm.env or pass --project-id" >&2; exit 2; }

token="$(secret-tool lookup "service" "$BWS_KEYRING_SERVICE" "account" "$BWS_KEYRING_ACCOUNT")"
exec env BWS_ACCESS_TOKEN="$token" \
  bws run --no-inherit-env --project-id "$BWS_PROJECT_ID" -- "$@"
```

Optional `~/.bashrc` helper (still **no** exported secrets):

```bash
bws() { BWS_ACCESS_TOKEN="$(secret-tool lookup service bws account laptop-agents)" command bws "$@"; }
```

---

## Daily use

```bash
# Child sees project env; parent does not
sm-run -- your-agent-or-ide "$@"

# Sanity check
sm-run -- bash -c 'test -n "${JIRA_API_TOKEN:-}" && echo child: ok'
printenv JIRA_API_TOKEN || echo "parent: unset (expected)"
```

**IDE wrapper** (example):

```bash
#!/usr/bin/env bash
exec sm-run -- /path/to/your-ide "$@"
```

Point desktop `Exec=` at that wrapper if you launch from the app menu.

**Admin/debug** — list or inspect without splashing secrets into scrollback:

```bash
bws secret list "<your-project-uuid>"
bws secret get "<secret-uuid>" --output json | jq -r '.value | length'
```

Never use `secret-tool search service bws` for debugging (it prints values). Prefer `lookup | wc -c` for “token present” checks.

---

## Secret lifecycle (minimal ceremony)

**Principle:** the vault is the only control plane. The laptop holds the machine token and launcher config—never individual API keys in dotfiles.

| Event | You do | You do *not* do |
|-------|--------|------------------|
| New key for an agent | Add secret to the **right** SM project | `export` in bashrc “temporarily” |
| Rotate a secret | Edit in vault → restart `sm-run` children | Re-paste into `.env` / IDE settings |
| Rollback | Restore previous value in vault (backup / provider) → restart | Git revert on local env files |
| Rotate machine token | Regenerate in vault → `secret-tool store` once | Scatter token in many scripts |
| Lost laptop | Revoke/delete machine account → `secret-tool clear` | Assume bashrc cleanup was enough |

**Restart rule:** rotation is vault change + exit the long-lived process. No host file edits.

---

## Migrating off bashrc: the systemd ghost

If tokens were exported at **login**, GNOME-based sessions may keep them in `systemctl --user show-environment` until you unset them or log out.

Cleanup (adjust variable names):

```bash
systemctl --user unset-environment JIRA_API_TOKEN MY_API_KEY
dbus-update-activation-environment --unset=JIRA_API_TOKEN 2>/dev/null || true
unset JIRA_API_TOKEN MY_API_KEY
```

For a structured, redacted diagnosis (presence only, not values), use a small helper script that walks shell, `/proc`, `systemd --user`, and startup files—useful once during migration, not as a daily security ritual. [Download `debug_env_persistence.sh`](files/debug_env_persistence.sh).

Verification without leaking material:

```bash
systemctl --user show-environment | grep -E 'JIRA|MY_' || echo "systemd: clean"
secret-tool lookup service bws account laptop-agents | wc -c
```

---

## How this maps to industry-standard patterns

Different products, same job: **identity → run wrapper → materialize secrets for one process tree**.

| Pattern | Bootstrap | Delivery | Typical home |
|---------|-----------|----------|--------------|
| **Bitwarden SM + `bws run`** (this post) | Machine token | `bws run --no-inherit-env` | Solo dev, local agents |
| **1Password / `op run`** | Service account / session | `op run --` | Same model, different CLI |
| **Doppler / Infisical** | Project token or OIDC | `doppler run --` | Teams, many apps, CI |
| **Vault Agent** | AppRole / K8s auth | Templates + `exec` | Servers, dynamic TTL |
| **Cloud workload identity** | None on host | SDK / OIDC | CI, cloud runtimes |
| **SOPS + age** | Age key in keyring | Decrypt at use time | Repo-bound config |
| **systemd `LoadCredential=`** | Unit path | FD to service | Daemons, not IDEs |
| **External Secrets (K8s)** | Cluster identity | Operator → Secret | Pods at runtime |

**When to graduate:**

- More people and CI → OIDC and project tokens (Doppler-style) or cloud IAM, not more keyring entries per developer.
- Need dynamic credentials and per-access audit → Vault or cloud SM with workload identity, not static env injection.
- Non-prod config in git → SOPS; keep API keys in SM.

---

## Anti-patterns we stepped on

| Trap | Why it hurts | Instead |
|------|--------------|---------|
| One big project for “all my keys” | Every `sm-run` consumer gets the union set | Smallest project per launcher |
| `eval` / `secret get --output env` in workflow | Secrets in interactive shell again | `sm-run` only |
| `export BWS_ACCESS_TOKEN` in profile | Session-wide bootstrap | `env BWS_ACCESS_TOKEN=… bws …` per call |
| “Child only” = “agent can’t exfil” | You **want** the child to see API env | Trust zones, restart, isolation when needed |
| Daily `printenv` performance | Theatre without changing inheritance | Fix delivery once; verify on migration |

---

## Summary

1. **Do not** store API keys in shell startup files on modern Linux desktops—they leak into `systemd --user` and every app you open.
2. **Do** store one SM machine-account token in the OS keyring and fetch project secrets at launch.
3. **Do** inject with `bws run --no-inherit-env` via a single launcher (`sm-run`) so UX stays simple and flags stay consistent.
4. **Size** SM projects for blast radius; **rotate** in the vault and restart consumers; **don’t** pretend the keyring is an app firewall.
5. **Recognize** the same pattern in the rest of the industry—so when the team or CI outgrows a laptop wrapper, you know which direction to grow.

---

## Downloads

| File | Purpose |
|------|---------|
| [sm-run.sh](files/sm-run.sh) | Launcher: keyring → `bws run --no-inherit-env` |
| [debug_env_persistence.sh](files/debug_env_persistence.sh) | One-time migration check (masked output) |

---

*License: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) — attribute and link back if you fork the pattern.*