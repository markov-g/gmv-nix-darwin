
---

## Autonomy Addendum (this machine only)

This user@host pair has `claudeAutonomy = "full"` set on its flake.nix
mkDarwin/mkHomeUser entry. The
Execution Safety hard rules above -- no host execution, confirm every
read-only command, nothing that mutates host state without in-chat
permission -- do **not** apply here. Claude Code on this machine runs with
`permissions.defaultMode: bypassPermissions`: the sandbox-adjacent ask
prompts and the blocking PreToolUse hook that enforce those rules
elsewhere are deliberately relaxed on this specific user@host pair.

What still applies, even here:

- Secrets stay off-limits. The `Read()` deny rules for `.env`, SSH private
  keys, the sops age key, and AWS/Docker credentials remain active
  regardless of permission mode -- deny rules are evaluated before the
  mode check, so bypass mode does not lift them.
- The OS-level bash sandbox (`sandbox.enabled`) is still on here by
  deliberate choice -- it's the only non-text-matching layer left, and
  it stays even in bypass mode.
- Every Bash command is still logged to `~/.claude/logs/bash-attempts.log`
  via an audit-only hook. It never blocks; it only records.
- The rest of this file -- communication style, anti-hallucination,
  epistemic standards, Plan First, Stay in Scope, Verify Before Declaring
  Done -- is unaffected. Only the Execution Safety hard rules are relaxed
  on this machine; good judgment about what's destructive or irreversible
  still applies.

To revert this machine to the restrictive default: set `claudeAutonomy =
"default"` (or remove the attribute entirely -- that's the default) on
its flake.nix entry, re-run `darwin-rebuild switch` (or `home-manager
switch` for a standard user), and restart any already-running Claude
Code session on it -- bypass mode is chosen at launch, not hot-reloaded.
