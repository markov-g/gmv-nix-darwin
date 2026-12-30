{
  description = "GMv's macOS Nix setup — nix-darwin + Home-Manager (multi-machine)";

  inputs = {
    nixpkgs      .url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    nix-darwin   .url = "github:LnL7/nix-darwin";
    nix-darwin   .inputs.nixpkgs.follows = "nixpkgs";

    home-manager .url = "github:nix-community/home-manager";
    home-manager .inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    ######################################
    # Homebrew bootstrap (nix-homebrew)
    ######################################
    nix-homebrew.url   = "github:zhaofengli/nix-homebrew";
    # NEW: pin brew engine directly so it can't drift behind homebrew-core
    brew-src = {
      url = "github:Homebrew/brew";   # tracks latest brew
      flake = false;
    };
    nix-homebrew.inputs.brew-src.follows = "brew-src";

    homebrew-core  = { url = "github:homebrew/homebrew-core";  flake = false; };
    homebrew-cask  = { url = "github:homebrew/homebrew-cask";  flake = false; };
    xtool-org-tap  = { url = "github:xtool-org/homebrew-tap";  flake = false; };

    # FlakeHub
    fh.url = "https://flakehub.com/f/DeterminateSystems/fh/*";

    kylef-formulae = { url = "github:kylef/homebrew-formulae"; flake = false; };
    swiftbrew-tap  = { url = "github:swiftbrew/homebrew-tap";  flake = false; };
    sdkman-tap     = { url = "github:sdkman/homebrew-tap";     flake = false; };

    # Engram (local-only persistent memory MCP server) -- see brews.nix and
    # opencode.jsonc's "mcp.engram" block.
    gentleman-programming-tap = { url = "github:Gentleman-Programming/homebrew-tap"; flake = false; };

    # Archify (archify.si) -- UML/diagram-generation Agent Skill for Claude
    # Code / Codex / OpenCode. Pinned at a release tag instead of installed
    # via the upstream `npx -y skills@latest add ...` CLI: that command just
    # fetches this same GitHub repo and copies files into a skill directory,
    # so fetching it declaratively via Nix and symlinking it in (gated by
    # enableArchify, see flake.nix's mkDarwin/mkHomeUser and home.nix) gets
    # the same result with zero npx/npm and full reproducibility. Whole repo
    # fetched (flake=false, no sparse checkout available for a plain GitHub
    # tarball) -- only the archify/ and archify-pr/ subdirectories are
    # actually symlinked anywhere; the rest (docs/, test/, website/, etc.)
    # sits unused in the Nix store, same tradeoff already accepted for
    # homebrew-core/homebrew-cask below.
    archify-skill = { url = "github:tt-a1i/archify/v3.3.5"; flake = false; };
  };

  outputs = { self, nixpkgs, nix-darwin, home-manager, nix-homebrew, ... }@inputs:

  let
    # ── Helper: build a darwinSystem for one machine ─────────────────────────
    # host, user, system, and every per-machine toggle below are injected into
    # every module via specialArgs. To add a machine: copy a block in
    # darwinConfigurations below.
    #
    # enableEngram: local-only memory MCP server (Homebrew tap/cask,
    # opencode.jsonc "mcp.engram" block, the brew-trust activation reminder --
    # all gated off this one flag). Off by default: gentleman-programming/tap
    # requires a one-time, manual, interactive `brew trust` per formula/cask
    # on first use (Homebrew's Tap Trust security gate -- see
    # docs.brew.sh/Taps -- has no declarative/non-interactive bypass), so
    # it's opt-in per machine rather than silently applied everywhere.
    # NOTE: a host's Homebrew install is shared by every local user, but this
    # flag is only visible to the darwinConfiguration/homeConfiguration call
    # site it's set on -- if a host has both an admin (mkDarwin) and a
    # standalone (mkHomeUser) account, set enableEngram on both call sites
    # for that host to keep them in sync. Only one physical host
    # (minidevbox) uses this today; see both call sites below.
    #
    # claudeAutonomy: "default" (restrictive -- plan-first, deny/ask lists,
    # blocking PreToolUse hook; matches CLAUDE.md's Execution Safety rules)
    # or "full" (permissions.defaultMode = "bypassPermissions", audit-only
    # hook instead of the blocking one, sandbox stays enabled, secret-file
    # Read() denies stay active -- see home.nix's claudeSettingsAutonomous
    # and .codex/AGENTS-autonomy-addendum.md for exactly what does and does
    # not change). Per-user@host, not per-host: bypass mode is chosen at
    # process launch by a specific OS account, so a host with more than one
    # user needs this set individually per account, unlike enableEngram.
    #
    # enableArchify: Claude/Codex/OpenCode skill from archify.si -- see the
    # archify-skill flake input above and home.nix for what gets symlinked.
    # Same host-wide-but-set-per-call-site caveat as enableEngram.
    #
    # claudeSettingsManaged: true (default) deploys ~/.claude/settings.json as
    # a read-only Nix store symlink like every other dotfile. Set false to
    # skip that home.file entry entirely, leaving the path a plain writable
    # file -- used on SE1FXHLQH3MTP so a Siemens-managed provisioning tool can
    # overwrite it with a corporate config without home-manager reverting it
    # on the next activation. home-manager-only concern, so it's threaded
    # into extraSpecialArgs below, not the top-level specialArgs.
    #
    # enableManagedClaudeCode: false (default) deploys ~/.zshrc and ~/.profile
    # verbatim. Set true to append two extra lines (token-env sourcing,
    # ~/.local/bin PATH) matching exactly what Siemens's managed-claude-code
    # installer (post-install.sh) itself writes to a shell profile by
    # default -- see home.nix's managedClaudeCodeSnippet comment for why.
    # Used on SE1FXHLQH3MTP so that installer's own idempotency check
    # recognizes the profile as already set up instead of crashing trying to
    # append to a read-only Nix-managed file.
    mkDarwin = { host, user, system ? "aarch64-darwin", enableMas ? true, enableEngram ? false, claudeAutonomy ? "default", enableArchify ? false, claudeSettingsManaged ? true, enableManagedClaudeCode ? false }:
      nix-darwin.lib.darwinSystem {
        specialArgs = { inherit host user inputs enableMas enableEngram claudeAutonomy enableArchify; };

        modules = [
          # ── Set target platform (replaces deprecated `system` arg) ───────
          { nixpkgs.hostPlatform = system; }

          # ── macOS-level configuration ──────────────────────────────────────
          ./modules/system.nix

          # home directory for the primary user
          ({ ... }: { users.users.${user}.home = "/Users/${user}"; })

          # ── Homebrew ───────────────────────────────────────────────────────
          nix-homebrew.darwinModules.nix-homebrew
          ({ ... }: { nix-homebrew = {
            enable      = true;
            user        = user;
            mutableTaps = true;
            autoMigrate = true;
            taps        = {};

            prefixes."/Users/${user}/PACKAGEMGMT/Homebrew" = {
              enable  = true;
              library = "/Users/${user}/PACKAGEMGMT/Homebrew/Library";
              taps = {
                "kylef/formulae" = inputs.kylef-formulae;
                "swiftbrew/tap"  = inputs.swiftbrew-tap;
                "sdkman/tap"     = inputs.sdkman-tap;
                "xtool-org/tap"  = inputs.xtool-org-tap;
              }
              # gentleman-programming/tap (Engram): only when enableEngram is
              # set on this machine's mkDarwin call (see the comment above
              # mkDarwin for why it's gated). The exact `brew trust` command
              # to run is printed during darwin-rebuild activation -- see
              # homebrew.nix. See casks.nix and opencode.jsonc for the
              # matching enableEngram-scoping.
              // (if enableEngram then {
                "gentleman-programming/tap" = inputs.gentleman-programming-tap;
              } else {});
            };
          }; })

          ./modules/homebrew.nix
          ./modules/homebrew/mas-install.nix

          # ── Home Manager ───────────────────────────────────────────────────
          home-manager.darwinModules.home-manager
          ({ ... }: {
            home-manager.useGlobalPkgs   = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = "hm-backup";
            home-manager.extraSpecialArgs = { inherit host user inputs enableEngram claudeAutonomy enableArchify claudeSettingsManaged enableManagedClaudeCode; };
            home-manager.sharedModules   = [ inputs.sops-nix.homeManagerModules.sops ];
            home-manager.users.${user}   = import ./modules/home.nix;
          })
        ];
      };

    # ── Helper: standalone Home Manager for standard (non-admin) users ───────
    # These users get dotfiles + Nix packages + brews-only Homebrew.
    # No darwin-rebuild needed — activate with:
    #   home-manager switch --flake .#<user>@<host>
    # Users & Groups; the other homeConfigurations entry is never activated.
    mkHomeUser = { user, host, system ? "aarch64-darwin", enableEngram ? false, claudeAutonomy ? "default", enableArchify ? false }:
      home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${system};
        extraSpecialArgs = { inherit inputs user host enableEngram claudeAutonomy enableArchify; };
        modules = [
          ./modules/home-standard.nix          # dotfiles + brews-only Homebrew
          inputs.sops-nix.homeManagerModules.sops
        ];
      };

  in {
    darwinConfigurations = {
      # Apply:  darwin-rebuild switch --flake .#<host>
      # Build:  darwin-rebuild build  --flake .#<host>  (no activation)

      # Every toggle is listed explicitly on every machine, even at its
      # default value -- the point is that a machine's full feature set is
      # readable from its own block, with nothing hidden behind an omitted
      # default. Defaults: enableMas = true, enableEngram = false,
      # claudeAutonomy = "default", enableArchify = false,
      # claudeSettingsManaged = true, enableManagedClaudeCode = false.

      "r1pp3r" = mkDarwin {
        host                    = "r1pp3r";
        user                    = "r1pp3r";
        system                  = "aarch64-darwin";
        enableMas               = true;
        enableEngram            = false;
        claudeAutonomy          = "default";
        enableArchify           = false;
        claudeSettingsManaged   = true;
        enableManagedClaudeCode = false;
      };

      "SE1L649RJQC4F" = mkDarwin {
        host                    = "SE1L649RJQC4F";
        user                    = "mch12700";    # different username on work machine
        system                  = "aarch64-darwin";
        enableMas               = true;
        enableEngram            = false;
        claudeAutonomy          = "default";
        enableArchify           = false;
        claudeSettingsManaged   = true;
        enableManagedClaudeCode = false;
      };

      "SE1FXHLQH3MTP" = mkDarwin {
        host                    = "SE1FXHLQH3MTP";
        user                    = "mch12700";    # different username on work machine
        system                  = "aarch64-darwin";
        enableMas               = true;
        enableEngram            = true;   # was added to the old engram-hosts.nix on origin/mac-mini (a2906cf), carried forward here
        claudeAutonomy          = "full";
        enableArchify           = true;
        claudeSettingsManaged   = false;  # Siemens-managed provisioning overwrites ~/.claude/settings.json; see mkDarwin's comment above
        enableManagedClaudeCode = true;   # pre-seeds ~/.zshrc and ~/.profile for Siemens's managed-claude-code installer; see mkDarwin's comment above
      };

      "minidevbox" = mkDarwin {
        host                    = "minidevbox";
        user                    = "r1pp3r";
        system                  = "aarch64-darwin";
        enableMas               = true;
        enableEngram            = true;
        claudeAutonomy          = "default";
        enableArchify           = false;
        claudeSettingsManaged   = true;
        enableManagedClaudeCode = false;
      };

      "minidevboxvm" = mkDarwin {
        host                    = "minidevboxvm";
        user                    = "devel";
        system                  = "aarch64-darwin";
        enableMas               = true;
        enableEngram            = false;
        claudeAutonomy          = "default";
        enableArchify           = false;
        claudeSettingsManaged   = true;
        enableManagedClaudeCode = false;
      };

      "openclaw" = mkDarwin {
        host                    = "openclaw";
        user                    = "r1pp3r";
        system                  = "aarch64-darwin";
        enableMas               = false;   # no Apple ID on this machine
        enableEngram            = false;
        claudeAutonomy          = "full";
        enableArchify           = true;
        claudeSettingsManaged   = true;
        enableManagedClaudeCode = false;
      };

      # Uncomment + fill in to add another machine (keep every key explicit):
      # "worklaptop" = mkDarwin {
      #   host                    = "worklaptop";
      #   user                    = "gmarkov";    # different username on work machine
      #   system                  = "aarch64-darwin";
      #   enableMas               = false;   # no Apple ID on this machine
      #   enableEngram            = false;
      #   claudeAutonomy          = "default";
      #   enableArchify           = false;
      #   claudeSettingsManaged   = true;
      #   enableManagedClaudeCode = false;
      # };
    };

    # ── Standalone Home Manager — standard users (brews only, no casks) ─────
    # This is a passive registry — nothing is activated unless you explicitly run:
    #   home-manager switch --flake .#<user>@<host>
    #
    # Rules:
    #   - Only list machines where you actually create a secondary user in macOS
    #     Users & Groups. Unlisted machines are unaffected.
    #   - XOR per machine: create ONE of llmautomation/devel in macOS, activate
    #     only that entry. The other entry is inert until used.
    #   - Adding a new machine: create the macOS account, add an entry here,
    #     then run home-manager switch as that user.
    homeConfigurations = {

      # Every toggle listed explicitly, even at its default -- same reasoning
      # as darwinConfigurations above. Defaults: enableEngram = false,
      # claudeAutonomy = "default", enableArchify = false. (No enableMas
      # here -- mkHomeUser never touches MAS at all.)

      # ── minidevbox — pick one: llmautomation (AI/automation workloads)
      #                           devel         (general dev work)
      "llmautomation@minidevbox" = mkHomeUser {
        user           = "llmautomation";
        host           = "minidevbox";
        enableEngram   = true;   # keep in sync with darwinConfigurations.minidevbox
        claudeAutonomy = "default";
        enableArchify  = true;
      };
      "devel@minidevbox" = mkHomeUser {
        user           = "devel";
        host           = "minidevbox";
        enableEngram   = true;   # keep in sync with darwinConfigurations.minidevbox
        claudeAutonomy = "full";
        enableArchify  = true;
      };

      # ── minidevboxvm — devel fits best for VM-based dev environments
      "devel@minidevboxvm" = mkHomeUser {
        user           = "devel";
        host           = "minidevboxvm";
        enableEngram   = false;
        claudeAutonomy = "full";
        enableArchify  = true;
      };

      "llmautomation@openclaw" = mkHomeUser {
        user           = "llmautomation";
        host           = "openclaw";
        enableEngram   = false;
        claudeAutonomy = "default";
        enableArchify  = false;
      };

      # Add future machines here as needed, e.g.:
      # "llmautomation@somenewhostname" = mkHomeUser {
      #   user           = "llmautomation";
      #   host           = "somenewhostname";
      #   enableEngram   = false;
      #   claudeAutonomy = "default";
      #   enableArchify  = false;
      # };
    };
  };
}
