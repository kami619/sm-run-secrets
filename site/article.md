This is a concrete setup for [OpenCode](https://opencode.ai) on a Linux workstation: the interactive shell has two aliases, a thin wrapper starts the real binary, and Bitwarden Secrets Manager injects `OPENAI_API_KEY` into that process only.

Delete an `export OPENAI_API_KEY=...` line from `~/.bashrc` and wait three days. Run `printenv` and the key is often still there. On GNOME, login-time exports are captured into `systemd --user` and passed into every new terminal after the file on disk is clean. OpenCode inherits that session if you start it from the shell, a desktop entry, or an alias that only execs the binary.

Moving the key into a password manager does not fix inheritance. The workstation keeps one bootstrap identity. OpenCode receives the inference key at launch.

## The OpenCode setup

None of these hold the inference key. The key exists only as a Bitwarden secret name, and only inside the OpenCode process:

| Piece | What it holds |
| --- | --- |
| `~/.bashrc` | Aliases only: `opencode` and `ocs` |
| `~/.local/bin/opencode-bws` | `exec sm-run -- /usr/local/bin/opencode "$@"` |
| `~/.local/bin/sm-run` | Keyring lookup, then `bws run --no-inherit-env` |
| Bitwarden SM project | A secret whose **name** is `OPENAI_API_KEY` |
| `~/.config/creds/sm.env` | Keyring account and project id, mode `0600` |

`opencode` is the normal launch. `ocs` is the same wrapper with OpenCode's `--standalone` flag. The flag is an argument to the OpenCode binary. `sm-run` does not interpret it.

```bash
alias opencode='~/.local/bin/opencode-bws'
alias ocs='~/.local/bin/opencode-bws --standalone'
```

```bash
#!/usr/bin/env bash
# ~/.local/bin/opencode-bws
# Absolute path: do not call `opencode` here.
exec sm-run -- /usr/local/bin/opencode "$@"
```

Change `/usr/local/bin/opencode` if your install lives somewhere else. Do not point it at the alias.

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
3. **Delivery.** `opencode-bws` calls `sm-run`, which calls `bws run --no-inherit-env` and then `/usr/local/bin/opencode`. The parent shell stays clean. A leftover `OPENAI_API_KEY` in `systemd --user` is not copied into OpenCode.

On `bws` 2.1.x the child sees project secrets such as `OPENAI_API_KEY`. It does not see `BWS_ACCESS_TOKEN`. The CLI consumes the bootstrap token and does not pass it down. `sm-run` sets that token with `env` for the `bws` process only. The OpenCode wrapper must not `export BWS_ACCESS_TOKEN`.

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

## Wire the aliases

```bash
chmod +x ~/.local/bin/sm-run ~/.local/bin/opencode-bws
```

Put only the aliases in `~/.bashrc`. Do not export `OPENAI_API_KEY` or `BWS_ACCESS_TOKEN` there.

A desktop launcher does not expand shell aliases. Set `Exec=` to `/home/you/.local/bin/opencode-bws`, not to `opencode`.

```bash
opencode
ocs

# Presence check. This does not print the key.
sm-run -- bash -c 'test -n "${OPENAI_API_KEY:-}" && echo child: ok'
printenv OPENAI_API_KEY || echo "parent: unset (expected)"
```

## Constraints specific to this OpenCode setup

These are the ways the setup fails while still looking installed.

**The Bitwarden secret name is the environment variable.** `bws run` exports each secret under its vault name. OpenCode reads `OPENAI_API_KEY` for model access. A secret stored as a private nickname is injected under that nickname, and OpenCode never sees a key. Rename the secret in the vault. Do not rename it in the wrapper.

**The alias exists only in interactive bash.** `alias opencode=...` does not apply to desktop `Exec=` lines, `systemd --user` units, or scripts. Those must call `~/.local/bin/opencode-bws` by path. A bash script also does not expand aliases unless `expand_aliases` is on, so the wrapper is a separate program, not a second copy of the alias.

**The wrapper must exec the OpenCode binary by absolute path.** `~/.local/bin` is often ahead of `/usr/local/bin` on `PATH`. If this wrapper is ever named `opencode`, or another `opencode` shim appears earlier on `PATH`, a bare `exec opencode` loops or starts the wrong program. `/usr/local/bin/opencode` avoids both. The wrapper file stays `opencode-bws` so it does not shadow the binary.

**`--standalone` is forwarded, not handled by `sm-run`.** `ocs` expands to `opencode-bws --standalone`. The wrapper runs `sm-run -- /usr/local/bin/opencode --standalone`. The `--` stops `sm-run` from parsing later flags. OpenCode receives `--standalone`.

**Do not export the bootstrap token in the wrapper.** `export BWS_ACCESS_TOKEN=...` puts the machine-account token in the wrapper process and relies on `bws` to strip it. `sm-run` passes the token only on the `bws` command (`env BWS_ACCESS_TOKEN=... bws run ...`). On `bws` 2.1.x the OpenCode process does not receive `BWS_ACCESS_TOKEN`. Keep it that way. Do not hardcode the token or the project id in `opencode-bws`; the project id lives in `sm.env`.

**`--no-inherit-env` is required for OpenCode, not optional.** Without it, `bws run` copies the parent environment and then adds the project secrets. An old `OPENAI_API_KEY` still sitting in the shell or in `systemd --user` is then visible to OpenCode beside, or instead of, the vault value. `sm-run` passes `--no-inherit-env` so OpenCode gets the project secrets and not the session leftovers.

**The project is the permission boundary.** `bws run` injects every secret in the project. The project OpenCode uses should contain the model keys that agent is supposed to have, not unrelated admin credentials. Adding a secret later widens the next OpenCode launch automatically.

**Rotation does not update a running OpenCode.** Edit the secret in the vault, then quit and start `opencode` again. The process keeps the environment it was given.

When debugging, do not print secret values into scrollback. `secret-tool search service bws` prints the token in plain text. Check length instead:

```bash
bws secret list "<your-project-uuid>"
bws secret get "<secret-uuid>" --output json | jq -r '.value | length'
secret-tool lookup service bws account laptop-agents | wc -c
```

## Cleaning up old systemd ghosts

If tokens were exported from `~/.bashrc` at login, the current GNOME session can still hold them in `systemd --user`. Clear them once during migration:

```bash
systemctl --user unset-environment OPENAI_API_KEY
dbus-update-activation-environment --unset=OPENAI_API_KEY 2>/dev/null || true
unset OPENAI_API_KEY
```

Confirm the session is clean without printing values:

```bash
systemctl --user show-environment | grep OPENAI_API_KEY || echo "systemd: clean"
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

* **Naming the vault secret anything but `OPENAI_API_KEY`.** OpenCode will not map a private name onto its OpenAI provider.
* **Calling `opencode` from the wrapper or from a `.desktop` file.** The alias is interactive-only, and a PATH lookup can hit the wrapper instead of `/usr/local/bin/opencode`.
* **`export BWS_ACCESS_TOKEN` or `export OPENAI_API_KEY` in `~/.bashrc` or in `opencode-bws`.** The first spreads the bootstrap token. The second puts the inference key back in the session `sm-run` is trying to keep clean.
* **Dropping `--no-inherit-env`.** Session leftovers are merged into OpenCode.
* **One SM project for every key.** Every OpenCode launch receives the whole project.
* **`eval` or `secret get --output env` in the interactive shell.** Secrets land back in the parent session.
* **Treating child isolation as exfiltration protection.** OpenCode can use the key you injected. Isolate an untrusted agent in another user or a VM, and split read and write access across machine accounts and projects.

## Downloads

| File | Purpose |
| --- | --- |
| [sm-run.sh](files/sm-run.sh) | Keyring lookup, then `bws run --no-inherit-env` |
| [debug_env_persistence.sh](files/debug_env_persistence.sh) | One-time migration check; output is masked |

---

*License: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).*
