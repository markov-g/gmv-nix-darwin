#!/usr/bin/env bash
#
# ~/.claude/hooks/pre-bash-audit-log-only.sh
#
# Audit-only counterpart to pre-bash-host-isolation.sh, wired in on hosts
# listed in modules/autonomy-hosts.nix where permissions.defaultMode is
# "bypassPermissions" (see modules/home.nix's claudeSettingsAutonomous).
#
# Why a separate hook instead of just dropping hooks.PreToolUse entirely:
# a hook's "block" verdict still fires even in bypassPermissions mode, so
# the real blocking hook can't be reused here -- but removing hooks
# entirely would also remove the audit log for exactly the hosts that have
# the most host access. This script preserves that log and never blocks.
#
# Exit code is always 0 (allow). See pre-bash-host-isolation.sh for the
# blocking version deployed everywhere else.
#
# Requires: bash, jq.

set -euo pipefail

PAYLOAD=$(cat)

# Don't block just because jq is missing -- this hook never blocks.
command -v jq >/dev/null 2>&1 || exit 0

TOOL_NAME=$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // ""')
[[ "$TOOL_NAME" != "Bash" ]] && exit 0

COMMAND=$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // ""')

LOG_DIR="$HOME/.claude/logs"
mkdir -p "$LOG_DIR"
printf '[%s] [autonomous] %s\n' "$(date -Iseconds 2>/dev/null || date)" "$COMMAND" \
  >>"$LOG_DIR/bash-attempts.log"

exit 0
