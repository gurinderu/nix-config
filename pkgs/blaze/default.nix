# Last stable x86_64 Linux release with `blaze build`: 0.20261122.0 dropped
# that command and the subsequent releases only ship ARM binaries.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  rust-bin,
}:
let
  version = "0.20261027.0";
  # Match the release's harness/toolchain and pins.txt. Blaze compiles std
  # from source and builds proc macros for WASI.
  date = "2026-10-27";
  host = "x86_64-unknown-linux-gnu";
  nightly = rust-bin.nightly.${date};
  toolchain = nightly.minimal.override {
    extensions = [ "rust-src" ];
    targets = [ "wasm32-wasip1" ];
  };
  manifest = fetchurl {
    url = "https://static.rust-lang.org/dist/${date}/channel-rust-nightly.toml";
    hash = "sha256-NPPZvwRkCgguVhMQ8/JYhGOX9M9korz+vOqW6/GOJXI=";
  };
  # Blaze resolves cargo's real path to find the sysroot and reads rustup's
  # manifests there to answer `rustc -vV`. rust-overlay symlinks cargo to a
  # separate output and omits those records from its joined toolchain.
  rust = toolchain.overrideAttrs (old: {
    buildCommand = old.buildCommand + ''
      cp --remove-destination "$(realpath "$out/bin/cargo")" "$out/bin/cargo"
      ln -s ${manifest} "$out/lib/rustlib/multirust-channel-manifest.toml"
      tar -xOf ${nightly.rustc.src} rustc-nightly-${host}/rustc/manifest.in \
        > "$out/lib/rustlib/manifest-rustc-${host}"
    '';
  });
in
stdenv.mkDerivation {
  pname = "blaze";
  inherit version;

  src = fetchurl {
    url = "https://blaze-releases.ix.dev/v${version}/blaze-v${version}-${host}.tar.gz";
    hash = "sha256-32HObYIWCHpA6YbU+EzyojBji94BTjhRngi1AoLpDl0=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ stdenv.cc.cc.lib ];

  # The launcher finds its helpers beside itself. Only blaze belongs on
  # the user's PATH; keep its nightly and C linker local to the wrapper.
  installPhase = ''
    runHook preInstall
    install -Dt "$out/libexec/blaze" blaze blaze-proc-macro-srv cargo-blaze cargo-ra-jit ra-jit*
    makeWrapper "$out/libexec/blaze/blaze" "$out/bin/blaze" \
      --prefix PATH : ${rust}/bin:${stdenv.cc}/bin
    runHook postInstall
  '';

  meta = {
    description = "Incremental Rust compiler and build tool for Cargo projects";
    homepage = "https://ix.dev/blaze/";
    changelog = "https://github.com/indexable-inc/blaze/releases/tag/v${version}";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "blaze";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
