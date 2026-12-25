# moshi-hook — host-side daemon + CLI for the Moshi iOS app: installs Claude
# Code (and other agent) hooks, serves the local Unix-socket bridge and the
# 127.0.0.1:24543 gateway, and keeps the WebSocket to Moshi for the inbox,
# Live Activities, usage and remote approvals.
#
# REPACK of upstream's prebuilt release, not a source build: the Go source
# (github.com/rjyo/moshi) is private, and rjyo/homebrew-moshi is a tap whose
# generated Formula/moshi-hook.rb carries the version, CDN tarball URLs and
# sha256 checksums for all four platforms. Parsing that formula straight from
# the `homebrew-moshi` flake input keeps this package pinned in flake.lock and
# lets `nix flake update` (or `nix flake update homebrew-moshi`) bump version
# and hashes together (upstream deletes old releases from the CDN, so keeping
# it current matters).
#
#   Linux:  statically linked Go binaries (`moshi-hook`, optional
#           `moshi-tunnel`) plus README/docs at the archive root, hence
#           sourceRoot = ".".
#   Darwin: the signed MoshiHook.app bundle the brew formula installs (it also
#           carries `mata`, the simulator host, and optional `moshi-tunnel`).
#           dontFixup is LOAD-BEARING on darwin: stripping would invalidate the
#           code signature.
#
# Self-update (`moshi-hook update`, and the daemon's `auto-update auto`
# default) cannot replace a /nix/store binary; bump via `nix flake update
# homebrew-moshi` instead and set `moshi-hook set auto-update off` on the host.
{
  lib,
  stdenvNoCC,
  fetchurl,
  homebrew-moshi,
}:
let
  formulaPath = "${homebrew-moshi}/Formula/moshi-hook.rb";
  formula = builtins.readFile formulaPath;

  versionMatch = builtins.match ''.*version "([^"]+)".*'' formula;
  version =
    if versionMatch != null then
      builtins.head versionMatch
    else
      throw "moshi-hook: could not parse version from ${formulaPath}";

  assets = {
    x86_64-linux = "moshi-hook_Linux_x86_64.tar.gz";
    aarch64-linux = "moshi-hook_Linux_arm64.tar.gz";
    aarch64-darwin = "moshi-hook-app_Darwin_arm64.tar.gz";
    x86_64-darwin = "moshi-hook-app_Darwin_x86_64.tar.gz";
  };

  system = stdenvNoCC.hostPlatform.system;
  asset = assets.${system} or (throw "moshi-hook: no upstream release for ${system}");

  srcMatch = builtins.match ''.*url "([^"]*/${lib.escapeRegex asset})"[[:space:]]+sha256 "([0-9a-f]{64})".*'' formula;
  url =
    if srcMatch != null then
      builtins.elemAt srcMatch 0
    else
      throw "moshi-hook: could not parse url/sha256 for ${asset} from ${formulaPath}";
  sha256 = builtins.elemAt srcMatch 1;
in
stdenvNoCC.mkDerivation {
  pname = "moshi-hook";
  inherit version;

  src = fetchurl {
    inherit url sha256;
  };

  sourceRoot = ".";
  dontConfigure = true;
  dontBuild = true;
  dontFixup = stdenvNoCC.hostPlatform.isDarwin;

  installPhase = ''
    runHook preInstall
  ''
  + (
    if stdenvNoCC.hostPlatform.isDarwin then
      ''
        mkdir -p $out/Applications $out/bin
        cp -R MoshiHook.app $out/Applications/
        ln -s $out/Applications/MoshiHook.app/Contents/MacOS/moshi-hook $out/bin/moshi-hook
        if [ -e $out/Applications/MoshiHook.app/Contents/MacOS/mata ]; then
          ln -s $out/Applications/MoshiHook.app/Contents/MacOS/mata $out/bin/mata
        fi
        if [ -e $out/Applications/MoshiHook.app/Contents/MacOS/moshi-tunnel ]; then
          ln -s $out/Applications/MoshiHook.app/Contents/MacOS/moshi-tunnel $out/bin/moshi-tunnel
        fi
      ''
    else
      ''
        install -Dm755 moshi-hook $out/bin/moshi-hook
        if [ -e moshi-tunnel ]; then
          install -Dm755 moshi-tunnel $out/bin/moshi-tunnel
        fi
        mkdir -p $out/share/doc/moshi-hook
        cp -R README.md docs $out/share/doc/moshi-hook/
      ''
  )
  + ''
    # The brew formula and install.sh both ship a `moshi` alias.
    ln -s moshi-hook $out/bin/moshi
    runHook postInstall
  '';

  meta = {
    description = "Daemon + CLI bridging AI coding agents (Claude Code hooks) to the Moshi iOS app";
    homepage = "https://getmoshi.app";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames assets;
    mainProgram = "moshi-hook";
  };
}
