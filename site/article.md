Delete an `export JIRA_API_TOKEN=...` line from `~/.bashrc` and wait three days. Run `printenv` and the token is often still there.

On Linux workstations running GNOME, login-time exports get captured into `systemd --user`. The session passes those variables into every new terminal long after you clean the file on disk. This gets risky fast when you run local coding agents and IDEs that inherit your entire session environment.

Simply moving keys into a password manager does not fix session inheritance. You need credential delivery: one bootstrap identity on the workstation, and secrets fetched at runtime only for the processes that need them.

This pattern uses Bitwarden Secrets Manager (SM), the `bws` CLI, and GNOME Keyring (`libsecret`) through a wrapper called `sm-run`. It works for any local agent, IDE, or CLI that reads standard environment variables.

## What this solves (and what it does not)

Security theatre is the gap between a threat model and daily habits. `printenv | grep` rituals, or injecting an entire vault project into one IDE for a week, do not keep secrets safe. Any process running as your user can also read an unlocked GNOME Keyring with `secret-tool lookup`.

| In scope | Out of scope |
| --- | --- |
| Stopping long-lived API keys in shell profiles and `systemd --user` | Stopping malware running as your Unix user |
| Storing one bootstrap machine-account token in the OS keyring | Enforcing per-app ACLs on a single-user workstation |
| Delivering chosen project secrets only to specific child processes | Stopping an authorized agent from using tokens you gave it |
| Rotating secrets in the vault and restarting consumers | Managing local rollback files on the laptop |

## How the architecture works

Three layers:

1. **Bootstrap.** Store one Bitwarden SM machine-account token (`0....`) in GNOME Keyring. Never put it in `~/.bashrc`.
2. **Scope.** Group secrets into small SM projects by capability. `bws run` injects every secret from a project into the child process. Keep projects small.
3. **Delivery.** Launch tools through `sm-run`, which calls `bws run --no-inherit-env`. The parent shell stays clean, and stale `systemd --user` exports do not leak into the child.

On `bws` 2.1.x, project keys such as `JIRA_API_TOKEN` appear in the child process. `BWS_ACCESS_TOKEN` does not: the CLI consumes the bootstrap token and does not pass it down.

## Containment rules that matter

Fixing session inheritance is only half the job. A long-lived agent pointed at a large secret project still holds every key in process memory and in agent context.

* Keep app secrets out of shell profiles, `environment.d`, and IDE dotfiles.
* Split SM projects by trust zone (`agents-dev` versus `break-glass-admin`).
* Always pass `--no-inherit-env` so old `systemd --user` variables stay out.
* Never run `eval "$(bws secret get ...)"`. That dumps secrets back into your interactive shell.
* Restart child processes after rotating a secret in the vault. `bws run` children keep the values they started with.
* Use a separate Linux user or a VM when you do not fully trust the agent.

## One-time workstation setup

### 1. Install the `bws` CLI

```bash
curl https://bws.bitwarden.com/install | sh
bws --version
```

Pin the version or verify the install script if your team requires a supply-chain check.

### 2. Configure Bitwarden SM

1. Go to **Organization → Secrets Manager → Machine accounts** and create an account such as `laptop-agents`.
2. Grant **Can read** only on the project that agent needs.
3. Copy the generated access token.

### 3. Save the token in GNOME Keyring

```bash
secret-tool store --label="bws laptop-agents" service bws account laptop-agents
# paste token when prompted
```

Use one `service` and `account` pair in every script. Mixed names fail silently at lookup time.

### 4. Optional config (no secrets)

Create `~/.config/creds/sm.env` with mode `0600`. The launcher sources this file as shell, so use `KEY=value` with no spaces around `=`:

```bash
BWS_KEYRING_ACCOUNT=laptop-agents
BWS_PROJECT_ID=<your-project-uuid>
```

## The launcher: `sm-run`

Save this to `~/.local/bin/sm-run` and run `chmod +x` on it. A copy is also [available here](files/sm-run.sh).

```bash
#!/usr/bin/env bash
# sm-run — run a command with Bitwarden SM project secrets (child only).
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

To run `bws` admin commands without exporting the token into the session, add this to `~/.bashrc`:

```bash
bws() { BWS_ACCESS_TOKEN="$(secret-tool lookup service bws account laptop-agents)" command bws "$@"; }
```

## Daily usage and debugging

```bash
# Child sees project env; parent does not
sm-run -- your-agent-or-ide "$@"

# Quick sanity check
sm-run -- bash -c 'test -n "${JIRA_API_TOKEN:-}" && echo child: ok'
printenv JIRA_API_TOKEN || echo "parent: unset (expected)"
```

To launch an IDE from a desktop menu, point the `.desktop` file `Exec=` line at a small wrapper:

```bash
#!/usr/bin/env bash
exec sm-run -- /path/to/your-ide "$@"
```

When debugging, do not print secret values into scrollback. `secret-tool search service bws` prints the token in plain text. Check length instead:

```bash
bws secret list "<your-project-uuid>"
bws secret get "<secret-uuid>" --output json | jq -r '.value | length'
secret-tool lookup service bws account laptop-agents | wc -c
```

## Cleaning up old systemd ghosts

If tokens were exported from `~/.bashrc` at login, the current GNOME session can still hold them in `systemd --user`. Clear them once during migration:

```bash
systemctl --user unset-environment JIRA_API_TOKEN MY_API_KEY
dbus-update-activation-environment --unset=JIRA_API_TOKEN 2>/dev/null || true
unset JIRA_API_TOKEN MY_API_KEY
```

Confirm the session is clean without printing values:

```bash
systemctl --user show-environment | grep -E 'JIRA|MY_' || echo "systemd: clean"
```

For a one-time, redacted walk of the shell, `/proc`, and startup files, use [debug_env_persistence.sh](files/debug_env_persistence.sh). That is a migration aid, not a daily control.

## Secret lifecycle

The vault is the only control plane. The laptop holds the bootstrap token and a project id.

| Event | Do this | Avoid this |
| --- | --- | --- |
| New key for an agent | Add the secret to the right SM project | A temporary `export` in `~/.bashrc` |
| Rotate a secret | Update the vault and restart `sm-run` processes | Pasting new values into `.env` or IDE settings |
| Rollback | Restore the previous value in the vault and restart | `git revert` on local env files |
| Rotate machine token | Regenerate in SM and run `secret-tool store` once | Copying the token into multiple scripts |
| Lost laptop | Revoke or delete the machine account, then `secret-tool clear` | Assuming local file deletion is enough |

## Where this fits with other tools

Same job everywhere: authenticate once, wrap the process, materialize secrets only for that process tree.

| Tool / pattern | Bootstrap identity | Delivery | Best fit |
| --- | --- | --- | --- |
| Bitwarden SM (`sm-run`) | Machine token in keyring | `bws run --no-inherit-env` | Individual devs and local agents |
| 1Password CLI | Service account or user session | `op run --` | Same model, different CLI |
| Doppler / Infisical | Project token or OIDC | `doppler run --` | Teams and CI |
| HashiCorp Vault Agent | AppRole or Kubernetes auth | Templates and `exec` | Servers, short-lived credentials |
| Cloud workload identity | None on the host (OIDC) | SDK or CLI session | CI and cloud runtimes |
| SOPS + age | Age key in the keyring | Decrypt at use time | Non-production config in git |
| systemd `LoadCredential=` | Path named by the unit | File descriptor to the service | System daemons |
| Kubernetes External Secrets | Cluster identity | Operator syncs a Secret | Pods |

Do not share a laptop keyring setup across a team. When CI or shared environments show up, move them to OIDC workload identity or Vault so credentials are short-lived and access is audited. Use SOPS when the thing in git is encrypted config, and keep API keys in a secrets manager.

## Common mistakes

* **One project for every key.** Every `sm-run` consumer receives the whole project. Scope projects to a task or trust zone.
* **`eval` or `secret get --output env` in an interactive shell.** Secrets land back in the parent session. Run the process under `sm-run`.
* **`export BWS_ACCESS_TOKEN` in the profile.** The bootstrap token becomes session-wide. Look it up per invocation.
* **Treating child isolation as exfiltration protection.** An authorized agent can use what you injected. Isolate untrusted agents, and split read and write access across machine accounts and projects.

## Downloads

| File | Purpose |
| --- | --- |
| [sm-run.sh](files/sm-run.sh) | Keyring lookup, then `bws run --no-inherit-env` |
| [debug_env_persistence.sh](files/debug_env_persistence.sh) | One-time migration check; output is masked |

---

*License: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).*
