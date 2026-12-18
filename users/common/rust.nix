# Rust build tooling: sccache as the rustc wrapper, plus global cargo profile
# defaults that cut debug-info weight.
#
# Incremental compilation stays at cargo's default (on). sccache cannot cache
# incremental units, so workspace-local crates are not cached — that is an
# accepted trade for fast direct local iteration. Dependencies are always built
# non-incrementally and do hit the cache, including across projects. Anything
# that wants full sccache coverage (rig candidate runs) sets CARGO_INCREMENTAL=0
# for itself, once it has its own artifact namespace and resource limits.
#
# Caveat worth remembering: the cache key includes the compiler hash, so
# projects pinned to different toolchains in their rust-toolchain.toml share
# nothing with each other.
#
# Profiles set here apply on top of every project's Cargo.toml, so no
# repository needs modifying; a repo's own .cargo/config.toml still wins.
{
  inputs,
  pkgs,
  lib,
  ...
}:
{
  # sccache from nixpkgs-unstable, not the hosts' stable nixpkgs: the server is
  # shared by every client on the machine, whoever starts it first, and
  # projects' dev shells (on unstable) start a newer one than stable ships. A
  # client older than the running server fails every compile on a protocol
  # error, so the user-wide client must keep up with unstable's.
  home.packages = [
    inputs.nixpkgs-unstable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.sccache
  ];

  home.sessionVariables = {
    RUSTC_WRAPPER = "sccache";
    SCCACHE_CACHE_SIZE = "32G";
  };

  # GC roots for what rustup-installed toolchains point into /nix/store. On
  # Linux nixpkgs' rustup patchelfs every binary it downloads: the interpreter
  # is set to the glibc rustup itself was built with, zlib goes into rpaths,
  # and gcc-ld/ld.lld becomes a script calling rustup's own
  # nix-support/ld-wrapper.sh. Nothing roots those paths once a flake update
  # moves rustup to a new build, so the next GC deletes them and every toolchain
  # installed by the old rustup dies with "No such file or directory" (2026-12:
  # stable, nightly and five pinned versions on cloud-vm). This step roots each
  # such path under ~/.local/state/nix/gcroots/rustup and drops roots no
  # toolchain references any more. A path already collected is substituted
  # back if a cache has it, else reported: reinstall that toolchain. Never
  # fails activation; a no-op without ~/.rustup.
  home.activation.rustupToolchainGcRoots = lib.mkIf pkgs.stdenv.hostPlatform.isLinux (
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      rustupToolchains="''${RUSTUP_HOME:-$HOME/.rustup}/toolchains"
      rustupRoots="''${XDG_STATE_HOME:-$HOME/.local/state}/nix/gcroots/rustup"
      if [[ -d $rustupToolchains ]]; then
        declare -A rustupKeep=()
        while IFS= read -r p; do
          rustupKeep[$p]=1
        done < <(
          # readelf prints the interpreter and RUNPATH reading headers only
          # (patchelf would read each 100+ MB librustc_driver whole); what it
          # rejects is a script, ld.lld's wrapper among them, read as text.
          find -H "$rustupToolchains"/* -type f \( -perm -u+x -o -name '*.so*' \) -print0 \
            | while IFS= read -r -d "" f; do
                ${pkgs.binutils-unwrapped}/bin/readelf -lWd "$f" 2>/dev/null || cat "$f"
              done \
            | grep -ao '/nix/store/[0-9a-z]\{32\}-[^/":[:space:]]*' \
            | sort -u
        )
        run mkdir -p "$rustupRoots"
        for p in "''${!rustupKeep[@]}"; do
          if ! run nix-store --realise "$p" --add-root "$rustupRoots/''${p#/nix/store/}" > /dev/null; then
            warnEcho "rustup: cannot root $p (collected and not substitutable); reinstall the toolchains using it"
          fi
        done
        for l in "$rustupRoots"/*; do
          if [[ -L $l && -z ''${rustupKeep[/nix/store/''${l##*/}]:-} ]]; then
            run rm -f "$l"
          fi
        done
      fi
    ''
  );

  home.file.".cargo/config.toml".text = ''
    # Managed by home-manager (users/common/rust.nix) — edit it there.

    [profile.dev]
    # Incremental is intentionally NOT set here — see the note above.

    # Full DWARF across the whole dependency tree dominates both link time and
    # target/ size. Line tables still give backtraces with file:line, which is
    # what a debug build needs day to day.
    debug = "line-tables-only"

    [profile.dev.package."*"]
    # Third-party crates are effectively never stepped through in a debugger.
    debug = false
  ''
  + lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''

    [build]
    # Darwin only (in practice: the fanless M2 Air, the only darwin host —
    # if a second one ever appears, lift this into a host-supplied option
    # instead of inheriting an 8-core constant). Unbounded cargo, often
    # several concurrent sessions of it, is what drove the 2026-07-30 and
    # 2026-09-02..05 load storms — e.g. five concurrent ~1GB `ld` processes
    # swapping the machine out — and every packet on this host crosses the
    # userspace sing-box daemon, so a build storm IS a network outage
    # (>50% tunnel-probe failures at load1 >= 64, zero the one night
    # without builds).
    #
    # Be honest about the bound this buys: `jobs` is PER INVOCATION, so
    # three concurrent sessions still reach 12 — it halves each session's
    # contribution, nothing more. It also sets concurrency, not QoS or
    # core affinity (macOS schedules by QoS class, so these still land on
    # P-cores). And nix-built Rust (net-observerd) never reads
    # this file at all — the cargo hook passes -j $NIX_BUILD_CORES, bounded
    # by nix.settings.cores in hosts/mac_aarch64/configuration.nix, which
    # also carries the QoS half (nix.daemonProcessType = "Background").
    # A machine-wide aggregate cap would need a wrapper/semaphore outside
    # cargo; not worth it until the per-session cap proves insufficient.
    jobs = 4
  '';
}
