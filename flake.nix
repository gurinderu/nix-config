{
  description = "System flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    nix-darwin.url = "github:LnL7/nix-darwin/nix-darwin-26.11";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager/release-26.11";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    # Blaze's private nightly, from the rust-overlay revision in its release lock.
    rust-overlay.url = "github:oxalica/rust-overlay/c7e9d512653a35ef4d5879c3df4d44d7b78d0e6d";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";
    nix-colors.url = "github:misterio77/nix-colors";
    nix-homebrew.url = "github:zhaofengli-wip/nix-homebrew";
    homebrew-core = {
      url = "github:homebrew/homebrew-core";
      flake = false;
    };
    homebrew-cask = {
      url = "github:homebrew/homebrew-cask";
      flake = false;
    };
    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";
    # net-observer: the Mac's network observer daemon (Rust; replaced the
    # retired shell observer 2026-09-16). Provides darwinModules.default, which
    # owns the launchd job, and packages.<system>.net-observerd. Kept on its own
    # nixpkgs (no `follows`): the daemon's rust-toolchain.toml pins the compiler
    # and libduckdb-sys builds its own DuckDB engine, so pointing it at this
    # host's nixpkgs would only risk a mismatch it cannot use.
    #
    # Was a temporary `git+file:` input while the packaging work sat unpushed;
    # that made this flake depend on a working copy on this machine and
    # reproducible nowhere else. Now upstream, so it is a plain github: URL and
    # the config evaluates on any host again. Advance it with
    # `nix flake update net-observer`.
    net-observer.url = "github:gurinderu/net-observer";
    # nix-claude-code: Anthropic's official prebuilt Claude Code binary,
    # repacked (fetchurl + autoPatchelf, auto-updater disabled in the wrapper)
    # and bumped upstream hourly; also offers a stable channel and per-version
    # pins. Used on cloud-vm and the thinkpad. Pure binary repack, so it follows our nixpkgs —
    # its own unstable pin would only add a lock node.
    # Advance with `nix flake update nix-claude-code`.
    nix-claude-code.url = "github:ryoppippi/nix-claude-code";
    nix-claude-code.inputs.nixpkgs.follows = "nixpkgs";
    # llm-agents.nix (numtide): packaged AI-agent tooling; we take clauth and
    # codegraph from it on cloud-vm. Deliberately NOT on `follows`: upstream
    # tracks nixpkgs-unstable and warns that a stable branch like ours will
    # break. Its binary cache is no longer configured, so these packages may
    # build locally.
    # Advance with `nix flake update llm-agents`.
    llm-agents.url = "github:numtide/llm-agents.nix";
    # codex-cli-nix: OpenAI's Codex CLI, used on cloud-vm. Follows our
    # nixpkgs-unstable (already locked for the Mac's pkgs-unstable) so it
    # adds no nixpkgs lock node of its own.
    codex-cli-nix.url = "github:sadjow/codex-cli-nix";
    codex-cli-nix.inputs.nixpkgs.follows = "nixpkgs-unstable";
    # opencode: taken straight from upstream (anomalyco/opencode) on cloud-vm,
    # not from nixpkgs or llm-agents. Tracks upstream main, so it is newer than
    # any released pin; it has no binary cache and builds locally. Follows our
    # nixpkgs-unstable so it adds no nixpkgs lock node of its own.
    # Advance with `nix flake update opencode`.
    opencode.url = "github:anomalyco/opencode";
    opencode.inputs.nixpkgs.follows = "nixpkgs-unstable";
    # system-manager (numtide): the root side of cloud-vm (systemConfigs.*,
    # hosts/cloud-vm/system), i.e. the systemd units standalone home-manager
    # cannot own. release-26.11 tracks our nixpkgs channel (main follows
    # nixos-unstable). Advance with `nix flake update system-manager`.
    system-manager.url = "github:numtide/system-manager/release-26.11";
    system-manager.inputs.nixpkgs.follows = "nixpkgs";
    # warpify: zellij plugin + CLI for binding clients to tabs. Provides
    # homeManagerModules.default, imported by hosts/cloud-vm/home.nix only.
    # Follows our nixpkgs/home-manager; the Rust toolchain comes from its
    # own rust-overlay pin (rust-toolchain.toml), so the build is unaffected.
    # Advance with `nix flake update warpify`.
    # Disabled for now (also commented out in hosts/cloud-vm/home.nix).
    # warpify.url = "github:gurinderu/warpify";
    # warpify.inputs.nixpkgs.follows = "nixpkgs";
    # warpify.inputs.home-manager.follows = "home-manager";
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nixpkgs-unstable,
      nix-darwin,
      home-manager,
      sops-nix,
      ...
    }:
    let
      mkPkgsUnstable =
        system:
        import nixpkgs-unstable {
          inherit system;
          config.allowUnfree = true;
        };
      # The hosts' own nixpkgs instance (hosts/cloud-vm/default.nix and the
      # Mac's nixpkgs.config both allow unfree): for exposing unfree local
      # packages, which plain legacyPackages refuses to evaluate.
      mkPkgsUnfree =
        system:
        import nixpkgs {
          inherit system;
          config.allowUnfree = true;
        };
    in
    {
      formatter.aarch64-darwin = nixpkgs.legacyPackages.aarch64-darwin.nixfmt-tree;
      formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt-tree;

      # rtk (Rust Token Killer) built from source. Exposed per-host so
      # `nix build .#rtk` works and home-manager can reference it.
      packages.aarch64-darwin.rtk = nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/rtk { };

      # netbird: repacked upstream macOS release (daemon + CLI + the 0.75 Wails
      # desktop app). Exposed so `nix build .#netbird` and
      # `nix run .#netbird.updateScript` work; the mac host consumes it via
      # callPackage in hosts/mac_aarch64/netbird.nix.
      packages.aarch64-darwin.netbird =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/netbird
          { };
      # Same derivation, linux_amd64 CLI + daemon only, at the same version;
      # cloud-vm consumes it via callPackage in hosts/cloud-vm/netbird.nix.
      packages.x86_64-linux.netbird = nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/netbird { };
      packages.x86_64-linux.rtk = nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/rtk { };

      # Indexable's Rust compiler for cloud-vm (nixpkgs' blaze is a C++ library).
      packages.x86_64-linux.blaze =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
        in
        pkgs.callPackage ./pkgs/blaze {
          rust-bin = inputs.rust-overlay.lib.mkRustBin { } pkgs;
        };

      # socktainer (Docker API over Apple Container) — repack of upstream's
      # prebuilt release binary; the mac host runs it as a launchd agent via
      # callPackage in hosts/mac_aarch64/socktainer.nix. Exposed so
      # `nix build .#socktainer` works on the Mac.
      packages.aarch64-darwin.socktainer =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/socktainer
          { };

      # osewa (persistent remote terminals) — repack of upstream's release
      # binaries at one version for both ends: the servers on cloud-vm and the
      # thinkpad (users/common/osewa-server.nix), the client on the Mac
      # (users/gurinderu/osewa.nix). Exposed so `nix build .#osewa` and
      # `nix run .#osewa.updateScript` work.
      packages.aarch64-darwin.osewa = nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/osewa { };
      packages.x86_64-linux.osewa = nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/osewa { };

      # codebase-memory-mcp (code-graph MCP server, UI variant) — repack of
      # upstream's release binaries; every host gets it from users/common
      # (home.nix + codebase-memory-ui.nix). Exposed so
      # `nix build .#codebase-memory-mcp` and
      # `nix run .#codebase-memory-mcp.updateScript` work.
      packages.aarch64-darwin.codebase-memory-mcp =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/codebase-memory-mcp
          { };
      packages.x86_64-linux.codebase-memory-mcp =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/codebase-memory-mcp
          { };

      # moshi-hook (Moshi iOS app bridge) — repack of upstream's release,
      # unfree (closed source), hence mkPkgsUnfree. cloud-vm gets it from
      # users/common/moshi-hook.nix; the darwin build is exposed too since
      # upstream ships one. Exposed so `nix build .#moshi-hook` works.
      packages.aarch64-darwin.moshi-hook =
        (mkPkgsUnfree "aarch64-darwin").callPackage ./pkgs/moshi-hook
          { };
      packages.x86_64-linux.moshi-hook = (mkPkgsUnfree "x86_64-linux").callPackage ./pkgs/moshi-hook { };

      # infinity (hydro-project coding agents) built from a pinned commit,
      # plus our OpenAI-compatible model provider; the thinkpad runs it against
      # a local llama.cpp model (hosts/thinkpad-x1-gen12/local-agents.nix).
      # Exposed so `nix build .#infinity` works.
      packages.x86_64-linux.infinity =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/infinity
          { };

      # The CVE snapshot net-observer's neighbour scanner reads on the Mac
      # (see pkgs/cve-snapshot). Exposed on both systems so the unpack recipe
      # is buildable/testable off-Mac (`nix build .#cve-snapshot`); the darwin
      # host consumes it via callPackage in hosts/mac_aarch64/default.nix.
      packages.aarch64-darwin.cve-snapshot =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./pkgs/cve-snapshot
          { };
      packages.x86_64-linux.cve-snapshot =
        nixpkgs.legacyPackages.x86_64-linux.callPackage ./pkgs/cve-snapshot
          { };

      darwinConfigurations."mac_aarch64" = import ./hosts/mac_aarch64 {
        inherit
          inputs
          self
          nix-darwin
          home-manager
          sops-nix
          ;
        pkgs-unstable = mkPkgsUnstable "aarch64-darwin";
      };

      # NB no `darwinPackages` output here any more: it was a nix-darwin
      # template leftover with zero consumers whose only observable effect
      # was a permanent "unknown flake output" warning on every check —
      # training the reader to skim warnings in a repo whose gate signal is
      # mostly warning text.

      # Formatting is ENFORCED, not just declared: with only a formatter
      # output and nothing referencing it from checks, the tree drifted from
      # its own style for months while `nix flake check` printed green (8
      # files as of 2026-09-09). The check runs the same nixfmt-tree wrapper
      # `nix fmt` uses (its treefmt config is embedded in the wrapper — the
      # reason an in-tree treefmt.toml would be dead configuration) over a
      # writable copy of the source, in --ci mode (fail on change, no cache).
      checks.x86_64-linux.formatting =
        nixpkgs.legacyPackages.x86_64-linux.runCommand "treefmt-check"
          {
            nativeBuildInputs = [ self.formatter.x86_64-linux ];
          }
          ''
            cp -r ${self} source
            chmod -R +w source
            HOME=$TMPDIR treefmt --ci --tree-root source
            touch $out
          '';

      # Mechanical eval coverage for the Mac host. `nix flake check` forces
      # system.build.toplevel for nixosConfigurations but has NO darwin
      # equivalent — proven empirically 2026-09-05: a flake with a
      # guaranteed-throwing darwinConfigurations entry still gets "all checks
      # passed!". So without this every hosts/mac_aarch64 change ships with
      # zero eval coverage, and the first sign of a bad option (e.g. a
      # nix-darwin bump renaming nix.gc.* — its removed-option stubs are
      # already in the locked rev) is a failed `darwin-rebuild switch` on the
      # fail-closed Mac.
      #
      # Shape matters here, twice over. A `checks.aarch64-darwin.* = ...system`
      # entry would be SKIPPED by the default `nix flake check` on the
      # x86_64-linux box this repo is edited on (checks run for the current
      # system only; nothing mechanical supplies --all-systems), and on the
      # Mac itself flake check REALISES its checks — building the entire
      # darwin closure on the fanless machine whose build storms this config
      # fights. So instead: a trivial x86_64-linux derivation whose ENV holds
      # the darwin system's drvPath — computing that env at instantiation
      # time forces the full darwin module eval on the default gate, while
      # the build itself is one echo. Residual gap, named on purpose: build
      # phases of darwin derivations (nix-darwin's shellcheck over activate,
      # writeShellScript's bash -n) still run only at switch time on the Mac.
      # unsafeDiscardStringContext is load-bearing: drvPath carries a
      # derivation context, and without discarding it this x86_64-linux check
      # would try to BUILD the referenced aarch64-darwin closure (observed:
      # "platform mismatch" on a darwin-only patch drv). Discarding keeps
      # exactly what we want — computing the string still forces the full
      # darwin module eval — while the check's own build stays one echo.
      # The net-observer input is deliberately NOT on `follows` (see the input
      # comment), which leaves a failure mode nothing else catches: `nix flake
      # update net-observer` bumps the input's own rev but keeps THIS lock's
      # old transitive pins (nixpkgs, rust-overlay, crate2nix, …), while the
      # upstream CI builds and pushes to cachix with the pins in net-observer's
      # OWN flake.lock. Different nixpkgs → different drv hashes → cachix never
      # hits, every switch rebuilds the ~30-min Rust closure on the fanless Mac,
      # and `nix path-info --sigs` shows `ultimate` (built locally) instead of a
      # cache signature. This check compares our locked pins for net-observer's
      # inputs against the flake.lock inside the fetched input itself and fails
      # on any drift. Re-sync = drop the net-observer node and its transitive
      # nodes from flake.lock, then `nix flake lock` (done 2026-09-18). The
      # comparison happens at instantiation (env var), the failure at build
      # time — a drifted lock still evaluates, so `nix flake show` and darwin
      # switches keep working while the gate goes red.
      checks.x86_64-linux.net-observer-lock-sync =
        let
          lib = nixpkgs.lib;
          ourLock = builtins.fromJSON (builtins.readFile "${self}/flake.lock");
          theirLock = builtins.fromJSON (builtins.readFile "${inputs.net-observer}/flake.lock");
          ourInputs = ourLock.nodes.${ourLock.nodes.root.inputs.net-observer}.inputs or { };
          theirInputs = theirLock.nodes.root.inputs;
          # An input value is a node key (string) or a `follows` path (list).
          revOf =
            lock: v:
            if builtins.isString v then
              lock.nodes.${v}.locked.rev or lock.nodes.${v}.locked.narHash or "?"
            else
              "follows:${lib.concatStringsSep "/" v}";
          allNames = lib.unique (builtins.attrNames ourInputs ++ builtins.attrNames theirInputs);
          lineFor =
            name:
            let
              ours = if ourInputs ? ${name} then revOf ourLock ourInputs.${name} else "MISSING";
              theirs = if theirInputs ? ${name} then revOf theirLock theirInputs.${name} else "MISSING";
            in
            lib.optional (ours != theirs) "  ${name}: ours=${ours} upstream=${theirs}";
        in
        nixpkgs.legacyPackages.x86_64-linux.runCommand "net-observer-lock-sync"
          {
            mismatchReport = lib.concatStringsSep "\n" (lib.concatMap lineFor allNames);
          }
          ''
            if [ -n "$mismatchReport" ]; then
              echo "net-observer transitive pins drifted from its own flake.lock:" >&2
              echo "$mismatchReport" >&2
              echo "re-lock: drop the net-observer nodes from flake.lock, then nix flake lock" >&2
              exit 1
            fi
            touch $out
          '';

      checks.x86_64-linux.mac-system-eval =
        nixpkgs.legacyPackages.x86_64-linux.runCommand "mac-system-eval"
          {
            macSystemDrv =
              builtins.unsafeDiscardStringContext
                self.darwinConfigurations."mac_aarch64".system.drvPath;
          }
          ''printf '%s\n' "$macSystemDrv" > $out'';

      # One-command setup of a fresh cloud-vm (README "Install").
      packages.x86_64-linux.bootstrap = import ./hosts/cloud-vm/bootstrap.nix {
        pkgs = nixpkgs.legacyPackages.x86_64-linux;
        home-manager = home-manager.packages.x86_64-linux.home-manager;
        system-manager = inputs.system-manager.packages.x86_64-linux.default;
      };

      homeConfigurations."cloud-vm" = import ./hosts/cloud-vm {
        inherit inputs nixpkgs home-manager;
      };

      # Root side of cloud-vm (system-manager, hosts/cloud-vm/system):
      # `cloud-vm` is the base every VM gets, `cloud-vm-netbird` adds the
      # NetBird daemon (cloud-vm-1). Applied with
      # `nix run .#system-manager -- switch --flake .#<name> --sudo`.
      systemConfigs = import ./hosts/cloud-vm/system {
        inherit inputs;
        hmConfig = self.homeConfigurations."cloud-vm".config;
      };
      # The system-manager CLI at the locked rev, for the switch above.
      packages.x86_64-linux.system-manager = inputs.system-manager.packages.x86_64-linux.default;

      # Eval coverage for cloud-vm, same shape and reasoning as mac-system-eval:
      # `nix flake check` does not evaluate homeConfigurations at all, and
      # building the activation package here would realise the whole closure.
      checks.x86_64-linux.cloud-vm-eval = nixpkgs.legacyPackages.x86_64-linux.runCommand "cloud-vm-eval" {
        activationDrv =
          builtins.unsafeDiscardStringContext
            self.homeConfigurations."cloud-vm".activationPackage.drvPath;
      } ''printf '%s\n' "$activationDrv" > $out'';

      # Same for both system-manager configs: flake check does not know
      # systemConfigs either.
      checks.x86_64-linux.cloud-vm-system-eval =
        nixpkgs.legacyPackages.x86_64-linux.runCommand "cloud-vm-system-eval"
          {
            systemDrvs = map (n: builtins.unsafeDiscardStringContext self.systemConfigs.${n}.drvPath) [
              "cloud-vm"
              "cloud-vm-netbird"
            ];
          }
          ''printf '%s\n' $systemDrvs > $out'';

      nixosConfigurations."thinkpad-x1-gen12" = import ./hosts/thinkpad-x1-gen12 {
        inherit
          inputs
          self
          nixpkgs
          home-manager
          ;
      };
    };
}
