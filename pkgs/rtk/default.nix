# rtk — "Rust Token Killer": a CLI that filters/compresses command output
# (git, cargo, npm, docker, …) before it reaches an LLM's context window,
# cutting 60–90% of tokens. Integrates with Claude Code via an auto-rewrite
# Bash hook (`rtk init -g`). Upstream ships no flake, so we build the pinned
# release from source with rustPlatform.buildRustPackage.
#
# EDITION: since 1.0 the default build links `rtk-engine` (engine/, BUSL-1.1:
# source-available, unfree to nixpkgs). We build the Apache-2.0 edition
# upstream ships as `rtk-oss` (`--no-default-features`): the same `rtk`
# binary with the hook rewrite system and every command filter, minus the
# engine-only `rtk pipeline`, PostToolUse compression and delegation tasks —
# none of which this config uses (users/common/rtk.nix wires only the
# PreToolUse `rtk hook claude`). Keeps the derivation free, so `nix flake
# check` and the hosts need no allowUnfree for it.
#
# Notes on the build:
#   * Cargo.lock has zero git dependencies, so a single cargoHash vendors the
#     whole closure — no per-crate outputHashes. It is a workspace (rtk, text,
#     engine, plugin) whose root package is the default member, so plain
#     `cargo build` builds only the `rtk` binary; proxy/ (rtk-proxy) is not a
#     member and is not built.
#   * build.rs only concatenates src/filters/*.toml into OUT_DIR at compile
#     time (no network), so it is reproducible in the sandbox.
#   * rusqlite asks for the `bundled` feature, but nixpkgs' cargoSetupHook
#     forces libsqlite3-sys to use pkg-config, so sqlite and pkg-config are
#     build inputs.
#   * ureq uses rustls, so no OpenSSL / Security-framework wiring is required.
#
# Bump: `nix run .#rtk.updateScript` from the repo root (nix-update against
# GitHub releases, which skips upstream's many dev-*-rc prereleases, and
# refreshes both the src hash and cargoHash).
{
  lib,
  rustPlatform,
  fetchFromGitHub,
  writeShellApplication,
  nix-update,
  pkg-config,
  sqlite,
}:
rustPlatform.buildRustPackage rec {
  pname = "rtk";
  version = "1.4.0";

  src = fetchFromGitHub {
    owner = "rtk-ai";
    repo = "rtk";
    rev = "v${version}";
    hash = "sha256-4YEhT+ATTsIAxdHz6RWZL+KvAVxETXJEjMa5MNLJ1NM=";
  };

  cargoHash = "sha256-j2dmb7a7Yf7jhOn3X1ehHT++jmV4MQTvUCU402AC4z0=";

  # The Apache-2.0 `rtk-oss` edition; see the header.
  buildNoDefaultFeatures = true;

  # nixpkgs 26.11's cargoSetupHook exports LIBSQLITE3_SYS_USE_PKG_CONFIG=1,
  # so libsqlite3-sys ignores rusqlite's `bundled` feature and asks pkg-config
  # for a system sqlite3. Provide both instead of fighting the hook.
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ sqlite ];

  # Upstream tests shell out to real tooling (git, the rtk binary, etc.), which
  # is unavailable / non-deterministic in the sandbox. Building the binary is
  # the goal here.
  doCheck = false;

  passthru.updateScript = writeShellApplication {
    name = "rtk-update";
    runtimeInputs = [ nix-update ];
    text = ''
      # Run from the repo root: resolves .#rtk for the current system and
      # rewrites pkgs/rtk/default.nix in place.
      exec nix-update --flake --use-github-releases rtk "$@"
    '';
  };

  meta = {
    description = "Rust Token Killer — compresses command output to cut LLM token usage";
    homepage = "https://github.com/rtk-ai/rtk";
    changelog = "https://github.com/rtk-ai/rtk/blob/v${version}/CHANGELOG.md";
    license = lib.licenses.asl20;
    mainProgram = "rtk";
    platforms = lib.platforms.unix;
  };
}
