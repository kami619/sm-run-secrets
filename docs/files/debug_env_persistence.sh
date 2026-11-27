#!/usr/bin/env bash
# debug_env_persistence.sh — diagnose why printenv shows VAR after removal from startup files.
# Usage: ./debug_env_persistence.sh [VAR_NAME]  (default: JIRA_API_TOKEN)
# Does NOT print secret values - only presence + metadata.

set -euo pipefail

VAR="${1:-JIRA_API_TOKEN}"
REDACTED="[REDACTED]"

mask_value() {
  local v="$1"
  if [[ -z "$v" ]]; then echo "<empty>"; else echo "$REDACTED (len=${#v})"; fi
}

header() { echo -e "\n=== $* ==="; }

check_present() {
  local source_name="$1"
  local present="$2"
  if [[ "$present" == "yes" ]]; then
    echo "✗ $source_name: PRESENT (leak)"
  else
    echo "✓ $source_name: absent"
  fi
}

header "1. Current shell (PID $$, PPID $PPID)"
if printenv "$VAR" >/dev/null 2>&1; then present_printenv=yes; else present_printenv=no; fi
check_present "printenv $VAR" "$present_printenv"
if [[ "$present_printenv" == "yes" ]]; then echo "  value: $(mask_value "$(printenv "$VAR")")"; fi

header "2. systemd --user show-environment"
if systemctl --user show-environment 2>&1 | grep -q "^${VAR}="; then
  echo "✗ systemd --user CONTAINS $VAR"
  echo "  Value: $(mask_value "$(systemctl --user show-environment 2>&1 | grep "^${VAR}=" | cut -d= -f2-)")"
else
  echo "✓ systemd --user does NOT contain $VAR"
fi

header "3. Startup files on disk"
found_in_files=0
for f in "$HOME/.bashrc" "$HOME/.profile" "$HOME/.bash_profile" "/etc/environment"; do
  if [[ -f "$f" ]] && grep -q "$VAR" "$f" 2>/dev/null; then
    echo "✗ FOUND reference in $f"
    found_in_files=1
  fi
done
[[ $found_in_files -eq 0 ]] && echo "✓ not in common startup files checked"

header "4. FIX (if systemd cache)"
cat <<EOF
  systemctl --user unset-environment $VAR
  dbus-update-activation-environment --unset=$VAR 2>/dev/null || true
  unset $VAR
EOF

header "Done. No secret values were printed."