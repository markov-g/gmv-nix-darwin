{ config, lib, pkgs, inputs, user, host, enableEngram ? false, claudeAutonomy ? "default", enableArchify ? false, claudeSettingsManaged ? true, enableManagedClaudeCode ? false, ... }:

let
  # ── opencode.jsonc generation (host-templated) ────────────────────────────
  # opencode.jsonc's "mcp" object is deliberately left open in the checked-in
  # file (see the NOTE comment at its end) -- the closing snippet appended
  # here determines whether the "engram" MCP entry exists in the deployed
  # file at all, rather than existing-but-disabled everywhere. This keeps
  # Engram genuinely absent (not just inert) on hosts that haven't accepted
  # its one-time manual `brew trust` step. See flake.nix's enableEngram param.
  engramEnabled = enableEngram;
  opencodeJsonc = pkgs.runCommand "opencode.jsonc" { } ''
    cat ${./dotfiles/macos/.config/opencode/opencode.jsonc} \
        ${if engramEnabled
          then ./dotfiles/macos/.config/opencode/opencode-engram-mcp-snippet.jsonc
          else ./dotfiles/macos/.config/opencode/opencode-no-engram-mcp-snippet.jsonc} \
        > $out
  '';

  # ── Per-machine full-autonomy toggle ──────────────────────────────────────
  # See flake.nix's claudeAutonomy param (on mkDarwin/mkHomeUser) for the
  # full rationale. claudeAutonomy = "full" gets Claude Code's
  # permissions.defaultMode = "bypassPermissions" instead of the restrictive
  # "default" deployed everywhere else.
  autonomyEnabled = claudeAutonomy == "full";

  claudeSettingsBase = lib.importJSON ./dotfiles/macos/.claude/settings.json;

  # A small, explicit, auditable delta from the hand-authored restrictive
  # file -- not a second hand-maintained JSON file that can silently drift.
  # Only the keys that need to change for bypassPermissions mode are
  # touched; env, model, sandbox, the secret-file Read() denies, marketplaces
  # and plugins are inherited unchanged from claudeSettingsBase.
  claudeSettingsAutonomous = claudeSettingsBase // {
    permissions =
      (builtins.removeAttrs claudeSettingsBase.permissions [ "disableBypassPermissionsMode" "ask" ])
      // { defaultMode = "bypassPermissions"; };
    hooks = {
      PreToolUse = [{
        matcher = "Bash";
        hooks = [{
          type    = "command";
          command = "~/.claude/hooks/pre-bash-audit-log-only.sh";
        }];
      }];
    };
    # settings.json is a read-only Nix store symlink, so Claude Code can't
    # persist the first-run bypass-mode acceptance dialog on its own --
    # without this, the dialog blocks every interactive start.
    skipDangerousModePermissionPrompt = true;
  };

  claudeSettingsAutonomousJson =
    pkgs.runCommand "claude-settings-autonomous.json" { } ''
      ${pkgs.jq}/bin/jq . ${pkgs.writeText "claude-settings-autonomous-raw.json"
        (builtins.toJSON claudeSettingsAutonomous)} > $out
    '';

  claudeSettingsJson =
    if autonomyEnabled
    then claudeSettingsAutonomousJson
    else ./dotfiles/macos/.claude/settings.json;

  # AGENTS.md: the single shared instructions file (Codex, OpenCode, and
  # Claude via CLAUDE.md's "@~/.codex/AGENTS.md" import) gets an appended
  # addendum on autonomy-enabled hosts explaining the Execution Safety hard
  # rules are relaxed there. Base file is untouched everywhere else.
  agentsMd =
    if autonomyEnabled
    then pkgs.runCommand "AGENTS.md" { } ''
      cat ${./dotfiles/macos/.codex/AGENTS.md} \
          ${./dotfiles/macos/.codex/AGENTS-autonomy-addendum.md} > $out
    ''
    else ./dotfiles/macos/.codex/AGENTS.md;

  # ── managed-claude-code (Siemens enterprise installer) pre-seeded shell blocks ──
  # See flake.nix's enableManagedClaudeCode param for the full rationale. These
  # two lines are byte-identical to what Siemens's managed-claude-code
  # post-install.sh itself writes to a shell profile by default (TOKEN_FILE
  # unset) -- see its profile_ensure_line()/step_s10()/s12_persist_path()
  # functions. Pre-seeding them lets the installer's own idempotency check
  # (grep -qF "# managed-claude-code: <id>") recognize the profile as already
  # set up and skip appending to it, which would otherwise fail with
  # "Permission denied" against a read-only Nix-managed file (installer error
  # MCC-E22). Not a spoof of the installer's verification -- it's satisfying
  # the same idempotency contract a second real run would satisfy on its own.
  managedClaudeCodeSnippet = ./dotfiles/macos/.managed-claude-code-snippet.sh;

  # Simple end-of-file append: safe for .profile (no exec/exit anywhere in it).
  mccAppend = baseFile:
    if enableManagedClaudeCode
    then pkgs.runCommand "managed-claude-code-merged" { } ''
      cat ${baseFile} ${managedClaudeCodeSnippet} > $out
    ''
    else baseFile;

  # .zshrc is NOT safe to append-at-the-end: its "Tmux autostart" section
  # either `exec`s into tmux (replacing the shell process outright) or exits
  # early when no TTY is attached, so content placed after it would never run
  # for the outermost pre-tmux shell or any non-interactive `zsh -c '...'`
  # invocation. .zshrc is therefore split into two source files at that exact
  # boundary -- .zshrc (everything before) and .zshrc.tmux-autostart (the
  # autostart section itself, unchanged) -- so the managed-claude-code
  # snippet can be spliced in between: it then runs unconditionally, before
  # tmux, before the no-TTY exit, every time, instead of depending on which
  # control-flow path a given shell happens to take.
  zshrcFile = pkgs.runCommand "zshrc-merged" { } (
    if enableManagedClaudeCode
    then ''
      cat ${./dotfiles/macos/.zshrc} ${managedClaudeCodeSnippet} ${./dotfiles/macos/.zshrc.tmux-autostart} > $out
    ''
    else ''
      cat ${./dotfiles/macos/.zshrc} ${./dotfiles/macos/.zshrc.tmux-autostart} > $out
    ''
  );

  profileFile = mccAppend ./dotfiles/macos/.profile.include_always;
in
{
  # Let Home Manager install and manage itself.
  programs.home-manager.enable = true;

  # Home Manager needs a bit of information about you and the
  # paths it should manage.
  home.username = user;
  home.homeDirectory = builtins.toPath "/Users/${user}";

  # packages to install
  home.packages = with pkgs; [
    # home-manager binary
    (inputs.home-manager.packages.${pkgs.stdenv.hostPlatform.system}.home-manager)
    # pkgs is the set of all packages in the default home.nix implementation
    direnv
    nix-direnv
    autojump    
  ];

  # Raw configuration files (shared across all users/machines)
  home.file = {
    # ── Shell ───────────────────────────────────────────────────
    ".zshrc".source    = zshrcFile;
    # .zshenv is intentionally NOT managed by Nix — it must remain a regular writable
    # file so that apps like ServBay can inject / rewrite their env blocks.
    # On a new machine, seed it once: cp modules/dotfiles/macos/.zshenv.seed ~/.zshenv
    # The compinit-fix block is injected automatically by the injectCompInitFix activation.
    ".zprofile".source = ./dotfiles/macos/.zprofile;

    # ── Git ─────────────────────────────────────────────────────
    ".gitconfig".source        = ./dotfiles/macos/.gitconfig;
    ".gitignore_global".source = ./dotfiles/macos/.gitignore_global;

    # ── Terminal utilities ───────────────────────────────────────
    ".tmux.conf".source = ./dotfiles/macos/.tmux.conf;
    ".inputrc".source   = ./dotfiles/macos/.inputrc;
    ".screenrc".source  = ./dotfiles/macos/.screenrc;
    ".xinitrc".source   = ./dotfiles/macos/.xinitrc;

    # ── Shell profile chain ──────────────────────────────────────
    ".profile.master".source         = ./dotfiles/macos/.profile.master;
    ".profile.include_always".source = ./dotfiles/macos/.profile.include_always;
    ".profile.nix".source            = ./dotfiles/macos/.profile.nix;
    ".profile.homebrew".source       = ./dotfiles/macos/.profile.homebrew;
    ".profile.macports".source       = ./dotfiles/macos/.profile.macports;
    ".profile.fink".source           = ./dotfiles/macos/.profile.fink;
    ".profile.pkgsrc".source         = ./dotfiles/macos/.profile.pkgsrc;
    ".profile.portage".source        = ./dotfiles/macos/.profile.portage;
    ".profile.kubectl".source        = ./dotfiles/macos/.profile.kubectl;

    # ── SSH ─────────────────────────────────────────────────────
    # NOTE: private key is managed via sops-nix (see secrets/README.md)
    ".ssh/config".source = ./dotfiles/macos/.ssh/config;

    # ── Sleep / wake hooks (used by macOS power management) ──────
    ".sleep"  = { source = ./dotfiles/macos/.sleep;  executable = true; };
    ".wakeup" = { source = ./dotfiles/macos/.wakeup; executable = true; };

    # ── .profile (legacy sh/bash entry-point → delegates to .profile.include_always) ──
    ".profile".source = profileFile;

    # ── ~/bin scripts ────────────────────────────────────────────
    "bin/bootstrap-macos.sh"                 = { source = ./dotfiles/macos/bin/bootstrap-macos.sh;                 executable = true; };
    "bin/install-determinate-nix.sh"         = { source = ./dotfiles/macos/bin/install-determinate-nix.sh;         executable = true; };
    "bin/install-macports.sh"                = { source = ./dotfiles/macos/bin/install-macports.sh;                executable = true; };
    "bin/clone-repos.sh"                     = { source = ./dotfiles/macos/bin/clone-repos.sh;                     executable = true; };
    "bin/create-darwin-volume.sh"            = { source = ./dotfiles/macos/bin/create-darwin-volume.sh;            executable = true; };
    "bin/macos-proxy.sh"                     = { source = ./dotfiles/macos/bin/macos-proxy.sh;                     executable = true; };
    "bin/nix-update-all.sh"                  = { source = ./dotfiles/macos/bin/nix-update-all.sh;                  executable = true; };
    "bin/send_command_to_all_tmux_vwindows.sh" = { source = ./dotfiles/macos/bin/send_command_to_all_tmux_vwindows.sh; executable = true; };
    "bin/startTor.sh"                        = { source = ./dotfiles/macos/bin/startTor.sh;                        executable = true; };
    "bin/update-fink"                        = { source = ./dotfiles/macos/bin/update-fink;                        executable = true; };
    "bin/update-homebrew"                    = { source = ./dotfiles/macos/bin/update-homebrew;                    executable = true; };
    "bin/update-macports"                    = { source = ./dotfiles/macos/bin/update-macports;                    executable = true; };
     "bin/claude-init-rules.sh"               = { source = ./dotfiles/macos/bin/claude-init-rules.sh;               executable = true; };
     "bin/omos"                               = { source = ./dotfiles/macos/bin/omos;                               executable = true; };

    # ── Scaffold directories (created via a .keep placeholder) ──
    "Applications/.keep".text              = "";
    "git-repos/.keep".text                 = "";
    "git-repos/github.com/.keep".text      = "";
    "git-repos/code.siemens.com/.keep".text = "";
    "git-repos/overleaf.com/.keep".text    = "";
    "git-repos/workspace/.keep".text       = "";
    "kubeconfig/.keep".text                = "";
    "orgfiles/.keep".text                  = "";

    # ── Neovim (LazyVim) ──────────────────────────────────────────────────────
    # Config is read-only from the nix store; plugins/data live in ~/.local/share/nvim
    ".config/nvim".source = ./dotfiles/macos/.config/nvim;
    ".config/mcphub/servers.json".source = ./dotfiles/macos/.config/mcphub/servers.json;

    # ── Zed ────────────────────────────────────────────────────────────────────
    # auto_install_extensions handles the extension set declaratively on
    # startup -- no manual Extensions-panel clicking. See the file's own
    # header comments for the GitHub/GitLab/Azure MCP secrets caveat.
    ".config/zed/settings.json".source = ./dotfiles/macos/.config/zed/settings.json;

    # ── Powerlevel10k prompt config ───────────────────────────────────────────
    # Generate with: p10k configure → then commit the result:
    #   cp ~/.p10k.zsh ~/.config/nix-darwin/modules/dotfiles/macos/.p10k.zsh
    ".p10k.zsh".source = ./dotfiles/macos/.p10k.zsh;

    # ── Claude Code config ────────────────────────────────────────────────────
    # Individual files are symlinked so the directory stays writable for
    # runtime state (session history, cache, logs, plugin data, etc.).
    ".herdr-start.sh" = {
      source     = ./dotfiles/macos/.herdr-start.sh;
      executable = true;
    };

    ".claude/CLAUDE.md".source         = ./dotfiles/macos/.claude/CLAUDE.md;
    # claudeSettingsManaged = false (see flake.nix's mkDarwin param) skips this
    # entry entirely, leaving ~/.claude/settings.json a plain, writable file
    # instead of a read-only Nix store symlink. Used on SE1FXHLQH3MTP so a
    # Siemens-managed provisioning tool can overwrite it with a corporate
    # config without fighting home-manager on every activation.
    ".claude/settings.json" = lib.mkIf claudeSettingsManaged { source = claudeSettingsJson; };
    ".claude/agents/adversary.md".source     = ./dotfiles/macos/.claude/agents/adversary.md;
    ".claude/agents/diff-reviewer.md".source = ./dotfiles/macos/.claude/agents/diff-reviewer.md;
    ".claude/hooks/pre-bash-host-isolation.sh" = {
      source     = ./dotfiles/macos/.claude/hooks/pre-bash-host-isolation.sh;
      executable = true;
    };
    # Audit-only hook used instead of the one above when claudeAutonomy =
    # "full" (flake.nix). Always deployed (harmless if unreferenced) so
    # flipping that param doesn't require a separate file dependency change.
    # See claudeSettingsAutonomous above.
    ".claude/hooks/pre-bash-audit-log-only.sh" = {
      source     = ./dotfiles/macos/.claude/hooks/pre-bash-audit-log-only.sh;
      executable = true;
    };
    ".claude/skills/diff-self-review/SKILL.md".source    = ./dotfiles/macos/.claude/skills/diff-self-review/SKILL.md;
    ".claude/skills/reflect/SKILL.md".source             = ./dotfiles/macos/.claude/skills/reflect/SKILL.md;
    ".claude/skills/verify-in-container/SKILL.md".source = ./dotfiles/macos/.claude/skills/verify-in-container/SKILL.md;
    # Matt Pocock skills
    ".claude/skills/teach/SKILL.md".source                  = ./dotfiles/macos/.claude/skills/teach/SKILL.md;
    ".claude/skills/teach/GLOSSARY-FORMAT.md".source        = ./dotfiles/macos/.claude/skills/teach/GLOSSARY-FORMAT.md;
    ".claude/skills/teach/LEARNING-RECORD-FORMAT.md".source = ./dotfiles/macos/.claude/skills/teach/LEARNING-RECORD-FORMAT.md;
    ".claude/skills/teach/MISSION-FORMAT.md".source         = ./dotfiles/macos/.claude/skills/teach/MISSION-FORMAT.md;
    ".claude/skills/teach/RESOURCES-FORMAT.md".source       = ./dotfiles/macos/.claude/skills/teach/RESOURCES-FORMAT.md;
    ".claude/skills/research/SKILL.md".source               = ./dotfiles/macos/.claude/skills/research/SKILL.md;
    ".claude/skills/wayfinder/SKILL.md".source              = ./dotfiles/macos/.claude/skills/wayfinder/SKILL.md;
    ".claude/skills/grill-me/SKILL.md".source               = ./dotfiles/macos/.claude/skills/grill-me/SKILL.md;
    ".claude/skills/handoff/SKILL.md".source                = ./dotfiles/macos/.claude/skills/handoff/SKILL.md;
    ".claude/skills/academic-writing/SKILL.md".source       = ./dotfiles/macos/.claude/skills/academic-writing/SKILL.md;
    ".claude/skills/grow/SKILL.md".source     = ./dotfiles/macos/.claude/skills/grow/SKILL.md;
    ".claude/skills/grow/CLASSIFY.md".source  = ./dotfiles/macos/.claude/skills/grow/CLASSIFY.md;
    ".claude/skills/grow/DIAGNOSE.md".source  = ./dotfiles/macos/.claude/skills/grow/DIAGNOSE.md;
    ".claude/skills/grow/SOLUTION.md".source  = ./dotfiles/macos/.claude/skills/grow/SOLUTION.md;
    ".claude/skills/grow/IMPLEMENT.md".source = ./dotfiles/macos/.claude/skills/grow/IMPLEMENT.md;
    ".claude/skills/grow/CONFUSION.md".source = ./dotfiles/macos/.claude/skills/grow/CONFUSION.md;
    ".claude/skills/grow/SURRENDER.md".source = ./dotfiles/macos/.claude/skills/grow/SURRENDER.md;
    ".claude/skills/grow/CHECK.md".source     = ./dotfiles/macos/.claude/skills/grow/CHECK.md;
    ".claude/skills/scholar/SKILL.md".source     = ./dotfiles/macos/.claude/skills/scholar/SKILL.md;
    ".claude/skills/scholar/FLAG.md".source      = ./dotfiles/macos/.claude/skills/scholar/FLAG.md;
    ".claude/skills/scholar/DEVELOP.md".source   = ./dotfiles/macos/.claude/skills/scholar/DEVELOP.md;
    ".claude/skills/scholar/FORMULATE.md".source = ./dotfiles/macos/.claude/skills/scholar/FORMULATE.md;
    ".claude/skills/scholar/DISCLOSE.md".source  = ./dotfiles/macos/.claude/skills/scholar/DISCLOSE.md;
    ".claude/skills/scholar/CHECK.md".source     = ./dotfiles/macos/.claude/skills/scholar/CHECK.md;
    ".claude/skills/improve-codebase-architecture/SKILL.md".source      = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/SKILL.md;
    ".claude/skills/improve-codebase-architecture/HTML-REPORT.md".source = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/HTML-REPORT.md;
    ".claude/skills/codebase-design/SKILL.md".source           = ./dotfiles/macos/.claude/skills/codebase-design/SKILL.md;
    ".claude/skills/codebase-design/DEEPENING.md".source       = ./dotfiles/macos/.claude/skills/codebase-design/DEEPENING.md;
    ".claude/skills/codebase-design/DESIGN-IT-TWICE.md".source = ./dotfiles/macos/.claude/skills/codebase-design/DESIGN-IT-TWICE.md;
    # Archify (archify.si): whole directories symlinked from the pinned
    # archify-skill flake input, not individual files like every skill above
    # -- it's a ~25MB bundled Node tool, not a markdown-only skill. Gated by
    # enableArchify (flake.nix), not deployed via the upstream npx installer.
    ".claude/skills/archify"    = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify"; };
    ".claude/skills/archify-pr" = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify-pr"; };
    ".claude/skills/terminal-browser/SKILL.md".source          = ./dotfiles/macos/.claude/skills/terminal-browser/SKILL.md;
    # ── Path-scoped rule templates (project-level scaffold) ───────────────────
    # These live at user level so they're version-controlled and synced across
    # machines via Nix. Project-level path-scoped rules (`.claude/rules/`) are
    # stamped into each repo via `claude-init-rules.sh` from these templates.
    ".claude/rules-templates/python.md".source = ./dotfiles/macos/.claude/rules-templates/python.md;
    ".claude/rules-templates/rust.md".source   = ./dotfiles/macos/.claude/rules-templates/rust.md;
    ".claude/rules-templates/swift.md".source  = ./dotfiles/macos/.claude/rules-templates/swift.md;
    ".claude/rules-templates/dotnet.md".source = ./dotfiles/macos/.claude/rules-templates/dotnet.md;

    # ── Codex config ──────────────────────────────────────────────────────────
    # config.toml is intentionally NOT symlinked (unlike every other managed
    # dotfile) -- Codex writes back to it constantly at runtime: project
    # trust-level answers, [notice] warning-acknowledgment flags, [tui]
    # state, and more, all via in-place edits that preserve comments. A
    # read-only Nix store symlink makes every one of those writes fail
    # ("read-only file" errors). See home.activation.seedCodexConfig below,
    # same seed-once-then-leave-alone pattern already used for ~/.zshenv.
    ".codex/AGENTS.md".source   = agentsMd;
    ".codex/hooks/pre-shell-host-isolation.sh" = {
      source     = ./dotfiles/macos/.codex/hooks/pre-shell-host-isolation.sh;
      executable = true;
    };
    # Shared skills: diff-self-review and verify-in-container use the same
    # nix store source as the .claude versions (replaces the old .codex ->
    # .claude directory symlinks). Both paths resolve to the same store path.
    ".codex/skills/diff-self-review/SKILL.md".source    = ./dotfiles/macos/.claude/skills/diff-self-review/SKILL.md;
    ".codex/skills/verify-in-container/SKILL.md".source = ./dotfiles/macos/.claude/skills/verify-in-container/SKILL.md;
    # Codex reflect is a separate copy -- it references shell-attempts.log
    # (not bash-attempts.log) and codex-tui.log rather than Claude's logs.
    ".codex/skills/reflect/SKILL.md".source = ./dotfiles/macos/.codex/skills/reflect/SKILL.md;
    # Matt Pocock skills (shared source with Claude)
    ".codex/skills/teach/SKILL.md".source                  = ./dotfiles/macos/.claude/skills/teach/SKILL.md;
    ".codex/skills/teach/GLOSSARY-FORMAT.md".source        = ./dotfiles/macos/.claude/skills/teach/GLOSSARY-FORMAT.md;
    ".codex/skills/teach/LEARNING-RECORD-FORMAT.md".source = ./dotfiles/macos/.claude/skills/teach/LEARNING-RECORD-FORMAT.md;
    ".codex/skills/teach/MISSION-FORMAT.md".source         = ./dotfiles/macos/.claude/skills/teach/MISSION-FORMAT.md;
    ".codex/skills/teach/RESOURCES-FORMAT.md".source       = ./dotfiles/macos/.claude/skills/teach/RESOURCES-FORMAT.md;
    ".codex/skills/research/SKILL.md".source               = ./dotfiles/macos/.claude/skills/research/SKILL.md;
    ".codex/skills/wayfinder/SKILL.md".source              = ./dotfiles/macos/.claude/skills/wayfinder/SKILL.md;
    ".codex/skills/grill-me/SKILL.md".source               = ./dotfiles/macos/.claude/skills/grill-me/SKILL.md;
    ".codex/skills/handoff/SKILL.md".source                = ./dotfiles/macos/.claude/skills/handoff/SKILL.md;
    ".codex/skills/academic-writing/SKILL.md".source       = ./dotfiles/macos/.claude/skills/academic-writing/SKILL.md;
    ".codex/skills/grow/SKILL.md".source     = ./dotfiles/macos/.claude/skills/grow/SKILL.md;
    ".codex/skills/grow/CLASSIFY.md".source  = ./dotfiles/macos/.claude/skills/grow/CLASSIFY.md;
    ".codex/skills/grow/DIAGNOSE.md".source  = ./dotfiles/macos/.claude/skills/grow/DIAGNOSE.md;
    ".codex/skills/grow/SOLUTION.md".source  = ./dotfiles/macos/.claude/skills/grow/SOLUTION.md;
    ".codex/skills/grow/IMPLEMENT.md".source = ./dotfiles/macos/.claude/skills/grow/IMPLEMENT.md;
    ".codex/skills/grow/CONFUSION.md".source = ./dotfiles/macos/.claude/skills/grow/CONFUSION.md;
    ".codex/skills/grow/SURRENDER.md".source = ./dotfiles/macos/.claude/skills/grow/SURRENDER.md;
    ".codex/skills/grow/CHECK.md".source     = ./dotfiles/macos/.claude/skills/grow/CHECK.md;
    ".codex/skills/scholar/SKILL.md".source     = ./dotfiles/macos/.claude/skills/scholar/SKILL.md;
    ".codex/skills/scholar/FLAG.md".source      = ./dotfiles/macos/.claude/skills/scholar/FLAG.md;
    ".codex/skills/scholar/DEVELOP.md".source   = ./dotfiles/macos/.claude/skills/scholar/DEVELOP.md;
    ".codex/skills/scholar/FORMULATE.md".source = ./dotfiles/macos/.claude/skills/scholar/FORMULATE.md;
    ".codex/skills/scholar/DISCLOSE.md".source  = ./dotfiles/macos/.claude/skills/scholar/DISCLOSE.md;
    ".codex/skills/scholar/CHECK.md".source     = ./dotfiles/macos/.claude/skills/scholar/CHECK.md;
    ".codex/skills/improve-codebase-architecture/SKILL.md".source      = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/SKILL.md;
    ".codex/skills/improve-codebase-architecture/HTML-REPORT.md".source = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/HTML-REPORT.md;
    ".codex/skills/codebase-design/SKILL.md".source           = ./dotfiles/macos/.claude/skills/codebase-design/SKILL.md;
    ".codex/skills/codebase-design/DEEPENING.md".source       = ./dotfiles/macos/.claude/skills/codebase-design/DEEPENING.md;
    ".codex/skills/codebase-design/DESIGN-IT-TWICE.md".source = ./dotfiles/macos/.claude/skills/codebase-design/DESIGN-IT-TWICE.md;
    # Archify -- see the .claude/skills/archify comment above. Codex also
    # needs a [skills.archify]/[skills.archify-pr] entry in config.toml to
    # actually register it (commented out there by default -- config.toml
    # is seed-once, not continuously Nix-managed, so uncomment it in your
    # own ~/.codex/config.toml too, not just here).
    ".codex/skills/archify"    = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify"; };
    ".codex/skills/archify-pr" = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify-pr"; };
    ".codex/skills/terminal-browser/SKILL.md".source          = ./dotfiles/macos/.claude/skills/terminal-browser/SKILL.md;

    # ── opencode config ───────────────────────────────────────────────────────
    # opencode reads ~/.claude/CLAUDE.md natively -- no symlink needed.
    # opencode reads project AGENTS.md natively; global AGENTS.md shared with Codex.
    ".config/opencode/opencode.jsonc".source     = opencodeJsonc;
    ".config/opencode/AGENTS.md".source          = agentsMd;
    ".config/opencode/dcp.jsonc".source          = ./dotfiles/macos/.config/opencode/dcp.jsonc;
    # oh-my-openagent.json kept in repo as reference but no longer deployed --
    # superseded by oh-my-opencode-slim.jsonc (plugin registered in opencode.jsonc).
    ".config/opencode/oh-my-opencode-slim.jsonc".source = ./dotfiles/macos/.config/opencode/oh-my-opencode-slim.jsonc;
    ".config/opencode/themes/siemens-brand.json".source = ./dotfiles/macos/.config/opencode/themes/siemens-brand.json;
  } // lib.optionalAttrs engramEnabled {
    # Local OpenCode plugin: a mechanical nudge when a memory save is overdue.
    # Auto-loaded from this directory at OpenCode startup (no opencode.jsonc
    # "plugin" array entry needed -- that array is for npm packages only; see
    # opencode.ai/docs/plugins "From local files"). Gated to the same
    # enableEngram flag as the MCP block itself -- meaningless without
    # Engram installed. See the file's own header comment for full rationale.
    ".config/opencode/plugins/engram-nudge.ts".source = ./dotfiles/macos/.config/opencode/plugins/engram-nudge.ts;
  } // {
    # Local OpenCode plugin: custom tool wrapping Siemens' Jev SystemOne
    # structured-decisions API (POST /v1/systemone -- typed noul/choice/score
    # questions with probabilities, NOT a chat model, so it can't be an
    # opencode.jsonc "provider" entry). Auto-loaded from this directory at
    # OpenCode startup, same mechanism as engram-nudge.ts above -- no
    # opencode.jsonc "plugin" array entry needed. Deployed unconditionally
    # (not gated like Engram) -- zero install dependency beyond the
    # CODE_SIEMENS_COM_LLM_API_KEY env var, which the tool itself checks for
    # and reports clearly if missing rather than failing opaquely.
    # See the file's own header comment for the full protocol/scope rationale.
    ".config/opencode/plugins/jev-systemone.ts".source = ./dotfiles/macos/.config/opencode/plugins/jev-systemone.ts;

    # ── Herdr config ──────────────────────────────────────────────────────────
    ".config/herdr/config.toml".source               = ./dotfiles/macos/.config/herdr/config.toml;

    # ── cmux config ───────────────────────────────────────────────────────────
    ".config/cmux/cmux.json".source                  = ./dotfiles/macos/.config/cmux/cmux.json;
    # Skills: shared sources from .claude/skills/ (same pattern as Codex).
    # reflect omitted -- references tool-specific log paths; add separately if needed.
    ".config/opencode/skills/diff-self-review/SKILL.md".source    = ./dotfiles/macos/.claude/skills/diff-self-review/SKILL.md;
    ".config/opencode/skills/verify-in-container/SKILL.md".source = ./dotfiles/macos/.claude/skills/verify-in-container/SKILL.md;
    ".config/opencode/skills/teach/SKILL.md".source                  = ./dotfiles/macos/.claude/skills/teach/SKILL.md;
    ".config/opencode/skills/teach/GLOSSARY-FORMAT.md".source        = ./dotfiles/macos/.claude/skills/teach/GLOSSARY-FORMAT.md;
    ".config/opencode/skills/teach/LEARNING-RECORD-FORMAT.md".source = ./dotfiles/macos/.claude/skills/teach/LEARNING-RECORD-FORMAT.md;
    ".config/opencode/skills/teach/MISSION-FORMAT.md".source         = ./dotfiles/macos/.claude/skills/teach/MISSION-FORMAT.md;
    ".config/opencode/skills/teach/RESOURCES-FORMAT.md".source       = ./dotfiles/macos/.claude/skills/teach/RESOURCES-FORMAT.md;
    ".config/opencode/skills/research/SKILL.md".source               = ./dotfiles/macos/.claude/skills/research/SKILL.md;
    ".config/opencode/skills/wayfinder/SKILL.md".source              = ./dotfiles/macos/.claude/skills/wayfinder/SKILL.md;
    ".config/opencode/skills/grill-me/SKILL.md".source               = ./dotfiles/macos/.claude/skills/grill-me/SKILL.md;
    ".config/opencode/skills/handoff/SKILL.md".source                = ./dotfiles/macos/.claude/skills/handoff/SKILL.md;
    ".config/opencode/skills/academic-writing/SKILL.md".source       = ./dotfiles/macos/.claude/skills/academic-writing/SKILL.md;
    ".config/opencode/skills/grow/SKILL.md".source     = ./dotfiles/macos/.claude/skills/grow/SKILL.md;
    ".config/opencode/skills/grow/CLASSIFY.md".source  = ./dotfiles/macos/.claude/skills/grow/CLASSIFY.md;
    ".config/opencode/skills/grow/DIAGNOSE.md".source  = ./dotfiles/macos/.claude/skills/grow/DIAGNOSE.md;
    ".config/opencode/skills/grow/SOLUTION.md".source  = ./dotfiles/macos/.claude/skills/grow/SOLUTION.md;
    ".config/opencode/skills/grow/IMPLEMENT.md".source = ./dotfiles/macos/.claude/skills/grow/IMPLEMENT.md;
    ".config/opencode/skills/grow/CONFUSION.md".source = ./dotfiles/macos/.claude/skills/grow/CONFUSION.md;
    ".config/opencode/skills/grow/SURRENDER.md".source = ./dotfiles/macos/.claude/skills/grow/SURRENDER.md;
    ".config/opencode/skills/grow/CHECK.md".source     = ./dotfiles/macos/.claude/skills/grow/CHECK.md;
    ".config/opencode/skills/scholar/SKILL.md".source     = ./dotfiles/macos/.claude/skills/scholar/SKILL.md;
    ".config/opencode/skills/scholar/FLAG.md".source      = ./dotfiles/macos/.claude/skills/scholar/FLAG.md;
    ".config/opencode/skills/scholar/DEVELOP.md".source   = ./dotfiles/macos/.claude/skills/scholar/DEVELOP.md;
    ".config/opencode/skills/scholar/FORMULATE.md".source = ./dotfiles/macos/.claude/skills/scholar/FORMULATE.md;
    ".config/opencode/skills/scholar/DISCLOSE.md".source  = ./dotfiles/macos/.claude/skills/scholar/DISCLOSE.md;
    ".config/opencode/skills/scholar/CHECK.md".source     = ./dotfiles/macos/.claude/skills/scholar/CHECK.md;
    ".config/opencode/skills/improve-codebase-architecture/SKILL.md".source      = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/SKILL.md;
    ".config/opencode/skills/improve-codebase-architecture/HTML-REPORT.md".source = ./dotfiles/macos/.claude/skills/improve-codebase-architecture/HTML-REPORT.md;
    ".config/opencode/skills/codebase-design/SKILL.md".source           = ./dotfiles/macos/.claude/skills/codebase-design/SKILL.md;
    ".config/opencode/skills/codebase-design/DEEPENING.md".source       = ./dotfiles/macos/.claude/skills/codebase-design/DEEPENING.md;
    ".config/opencode/skills/codebase-design/DESIGN-IT-TWICE.md".source = ./dotfiles/macos/.claude/skills/codebase-design/DESIGN-IT-TWICE.md;
    # Archify -- see the .claude/skills/archify comment above.
    ".config/opencode/skills/archify"    = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify"; };
    ".config/opencode/skills/archify-pr" = lib.mkIf enableArchify { source = inputs.archify-skill + "/archify-pr"; };
    ".config/opencode/skills/terminal-browser/SKILL.md".source          = ./dotfiles/macos/.claude/skills/terminal-browser/SKILL.md;
  };

  # ── Bootstrap activation scripts ─────────────────────────────────────────────

  # ── Bootstrap TPM (Tmux Plugin Manager) ──────────────────────────────────────
  home.activation.bootstrapTpm = lib.hm.dag.entryAfter ["writeBoundary"] ''
    TPM_DIR="$HOME/.tmux/plugins/tpm"
    if [ ! -d "$TPM_DIR/.git" ]; then
      echo "[bootstrap] Cloning TPM (Tmux Plugin Manager)..."
      $DRY_RUN_CMD /usr/bin/git clone --depth=1 https://github.com/tmux-plugins/tpm "$TPM_DIR"
      echo "[bootstrap] TPM cloned. Start tmux and press Ctrl-a I to install plugins."
    fi
  '';

  home.activation.bootstrapFzfGit = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ ! -f "$HOME/.fzf-git.sh/fzf-git.sh" ]; then
      echo "[bootstrap] Cloning fzf-git.sh..."
      $DRY_RUN_CMD /usr/bin/git clone --depth=1 https://github.com/junegunn/fzf-git.sh "$HOME/.fzf-git.sh"
    fi
  '';

  # Make the autonomy toggle's state visible at every activation, same as
  # homebrew.nix does for the Engram tap. See flake.nix's claudeAutonomy param.
  home.activation.autonomyNotice = lib.mkIf autonomyEnabled (
    lib.hm.dag.entryAfter ["writeBoundary"] ''
      echo "[autonomy] ${user}@${host} is running Claude Code with full autonomy (permissions.defaultMode=bypassPermissions, audit-only hook, sandbox still enabled). Set claudeAutonomy = \"default\" on this machine's flake.nix entry to change this."
    ''
  );

  # Seed ~/.codex/config.toml from the repo template on first run only, then
  # leave it alone -- same pattern as the ~/.zshenv seed below. Codex rewrites
  # this file in place at runtime (trust-level answers, [notice] flags, [tui]
  # state), so it can't be a Nix store symlink the way every other managed
  # dotfile is. Tradeoff: later edits to the repo's config.toml template do
  # NOT auto-propagate to already-bootstrapped machines -- diff and re-apply
  # by hand (e.g. `cp modules/dotfiles/macos/.codex/config.toml ~/.codex/` 
  # after reviewing what changed) when you want to pull in a repo update.
  home.activation.seedCodexConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
    CODEX_CONFIG="$HOME/.codex/config.toml"
    if [ ! -f "$CODEX_CONFIG" ]; then
      echo "[bootstrap] ~/.codex/config.toml not found — seeding from template..."
      $DRY_RUN_CMD mkdir -p "$HOME/.codex"
      $DRY_RUN_CMD cp "${./dotfiles/macos/.codex/config.toml}" "$CODEX_CONFIG"
      $DRY_RUN_CMD chmod u+w "$CODEX_CONFIG"
    fi
  '';

  # Generate an SSH key on first run if none exists.
  # On established machines the key is restored from sops secrets (or backup).
  home.activation.generateSshKey = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ ! -f "$HOME/.ssh/id_ed25519" ]; then
      echo "[bootstrap] No SSH key found — generating ed25519 key..."
      $DRY_RUN_CMD mkdir -p "$HOME/.ssh"
      $DRY_RUN_CMD chmod 700 "$HOME/.ssh"
      $DRY_RUN_CMD /usr/bin/ssh-keygen -t ed25519 -C "${user}@${host}" -N "" -f "$HOME/.ssh/id_ed25519"
      echo "[bootstrap] Public key (add to GitHub/GitLab/etc.):"
      cat "$HOME/.ssh/id_ed25519.pub"
      echo "[bootstrap] Then encrypt it into secrets/secrets.yaml with sops."
    fi
  '';

  # ── Inject compinit security fix into ~/.zshenv ───────────────────────────────
  # macOS /etc/zshrc calls compinit before ~/.zshrc loads. If /opt/homebrew is in
  # fpath (injected system-wide for all users), compinit fires an interactive
  # "insecure directories" prompt for any user who doesn't own those dirs.
  # ~/.zshenv loads before /etc/zshrc in the zsh startup chain, so a compinit
  # override placed there intercepts the call and forces -u (skip security check).
  #
  # ~/.zshenv is intentionally unmanaged (ServBay writes to it), so we inject a
  # clearly-marked block rather than replacing the whole file. The activation is
  # idempotent — it checks for the marker before writing.
  home.activation.injectCompInitFix = lib.hm.dag.entryAfter ["writeBoundary"] ''
    ZSHENV="$HOME/.zshenv"
    MARKER="# ── BEGIN compinit-fix"

    # Seed the file from the template if it doesn't exist yet
    if [ ! -f "$ZSHENV" ]; then
      echo "[bootstrap] ~/.zshenv not found — seeding from template..."
      $DRY_RUN_CMD cp "${./dotfiles/macos/.zshenv.seed}" "$ZSHENV"
    fi

    # Inject the fix block if the marker isn't already present
    if ! grep -qF "$MARKER" "$ZSHENV" 2>/dev/null; then
      echo "[bootstrap] Injecting compinit fix into ~/.zshenv..."
      $DRY_RUN_CMD tee -a "$ZSHENV" > /dev/null << 'ZSHENV_BLOCK'

# ── BEGIN compinit-fix (managed by home-manager — do not edit this block) ────
# macOS /etc/zshrc calls compinit before ~/.zshrc. This override intercepts
# that call and forces -u so the "insecure directories" prompt never fires.
# ~/.zshenv loads first in the zsh startup chain, before /etc/zshrc.
function compinit() {
  unfunction compinit
  autoload -Uz compinit
  compinit -u "$@"
}
# ── END compinit-fix ──────────────────────────────────────────────────────────
ZSHENV_BLOCK
      echo "[bootstrap] compinit fix injected."
    fi
  '';

  # ── Fix group-writable zsh completion dirs ───────────────────────────────────
  # brew install/upgrade recreates share/zsh/site-functions/ with 775 (group-writable).
  # compinit treats any group-writable dir in $fpath as insecure and prompts interactively.
  # The injectCompInitFix activation above handles the root cause; this fixes underlying
  # permissions so the dirs are actually secure after every darwin-rebuild / home-manager switch.
  home.activation.fixCompletionPerms = lib.hm.dag.entryAfter ["writeBoundary"] ''
    for d in \
      "${config.home.homeDirectory}/PACKAGEMGMT/Homebrew/share/zsh" \
      "${config.home.homeDirectory}/.antigen"
    do
      [ -d "$d" ] && find "$d" \( -perm -020 -o -perm -002 \) -exec chmod go-w {} \;
    done
  '';

  # ── sleepwatcher launchd agent ────────────────────────────────────────────────
  # sleepwatcher (installed via Homebrew) runs ~/.sleep on sleep and ~/.wakeup on wake.
  # The agent is defined here so nix-darwin/HM loads it automatically.
  launchd.agents.sleepwatcher = {
    enable = true;
    config = {
      Label            = "de.bernhard-baehr.sleepwatcher";
      ProgramArguments = [
        "${config.home.homeDirectory}/PACKAGEMGMT/Homebrew/bin/sleepwatcher"
        "-V"
        "-s" "${config.home.homeDirectory}/.sleep"
        "-w" "${config.home.homeDirectory}/.wakeup"
      ];
      RunAtLoad = true;
      KeepAlive = true;
    };
  };

  # ── Secrets (sops-nix) ───────────────────────────────────────────────────────
  # Bootstrap: generate age key once from SSH key:
  #   mkdir -p ~/.config/sops/age
  #   ssh-to-age -private-key -i ~/.ssh/id_ed25519 > ~/.config/sops/age/keys.txt
  # Then encrypt the secrets file:
  #   sops secrets/secrets.yaml
  # See secrets/README.md for the full bootstrap guide.
  #
  # Guarded with pathExists so the config evaluates cleanly on new machines
  # before secrets/secrets.yaml has been created.
  sops = lib.mkIf (builtins.pathExists ../secrets/secrets.yaml) {
    defaultSopsFile = ../secrets/secrets.yaml;
    defaultSopsFormat = "yaml";
    age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";

    secrets = {
      # Each entry decrypts to a file at the given path, mode 0600.
      # Keys must exist in secrets/secrets.yaml (encrypted with sops).
      # "netrc"                             = { path = "${config.home.homeDirectory}/.netrc";                                 mode = "0600"; };
      "aws_credentials"                   = { path = "${config.home.homeDirectory}/.aws/credentials";                       mode = "0600"; };
      "docker_config"                     = { path = "${config.home.homeDirectory}/.docker/config.json";                    mode = "0600"; };
      # "kube_config"                       = { path = "${config.home.homeDirectory}/.kube/config";                           mode = "0600"; };
      "ssh_private_key"                   = { path = "${config.home.homeDirectory}/.ssh/id_ed25519";                        mode = "0600"; };
      "ssh_public_key"                    = { path = "${config.home.homeDirectory}/.ssh/id_ed25519.pub";                    mode = "0644"; };
      "ssh_code_siemens_com-key"          = { path = "${config.home.homeDirectory}/.ssh/code_siemens_com-key";              mode = "0600"; };
      "ssh_id_rsa_multipass"              = { path = "${config.home.homeDirectory}/.ssh/id_rsa_multipass";                  mode = "0600"; };
      "ssh_id_rsa"                        = { path = "${config.home.homeDirectory}/.ssh/id_rsa";                            mode = "0600"; };
      "ssh_id_rsa.pub"                    = { path = "${config.home.homeDirectory}/.ssh/id_rsa.pub";                        mode = "0644"; };
      "ssh_id_rsa_code_siemens_com"       = { path = "${config.home.homeDirectory}/.ssh/id_rsa_code_siemens_com";           mode = "0600"; };
      "ssh_id_rsa_code_siemens_com.pub"   = { path = "${config.home.homeDirectory}/.ssh/id_rsa_code_siemens_com.pub";       mode = "0644"; };
      "ssh_id_rsa_manassah"               = { path = "${config.home.homeDirectory}/.ssh/id_rsa_manassah";                   mode = "0600"; };
      "ssh_minidevbox"                    = { path = "${config.home.homeDirectory}/.ssh/minidevbox";                        mode = "0600"; };
      "ssh_openclaw"                      = { path = "${config.home.homeDirectory}/.ssh/openclaw";                          mode = "0600"; };
      "ssh_r1pp3r-GitHub"                 = { path = "${config.home.homeDirectory}/.ssh/r1pp3r-GitHub";                     mode = "0600"; };
      "ssh_r1pp3r-GitHub.pub"             = { path = "${config.home.homeDirectory}/.ssh/r1pp3r-GitHub.pub";                 mode = "0644"; };
    };
  };

  # This value determines the Home Manager release that your
  # configuration is compatible with. This helps avoid breakage
  # when a new Home Manager release introduces backwards
  # incompatible changes.
  #
  # You can update Home Manager without changing this value. See
  # the Home Manager release notes for a list of state version
  # changes in each release.
  home.stateVersion = "25.11";
}
