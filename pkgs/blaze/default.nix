# Pin the std statics fix (indexable-inc/blaze#857) before `blaze build` was dropped.
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  makeRustPlatform,
  makeWrapper,
  rust-bin,
}:
let
  rev = "c9f47102ab76b710970ab9b8d31b91dfaa078350";
  # Match harness/toolchain. Blaze needs rust-src and supports WASI proc macros.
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
  # Keep cargo and the rustup manifests Blaze reads for `rustc -vV` in one sysroot.
  rust = toolchain.overrideAttrs (old: {
    buildCommand = old.buildCommand + ''
      cp --remove-destination "$(realpath "$out/bin/cargo")" "$out/bin/cargo"
      ln -s ${manifest} "$out/lib/rustlib/multirust-channel-manifest.toml"
      tar -xOf ${nightly.rustc.src} rustc-nightly-${host}/rustc/manifest.in \
        > "$out/lib/rustlib/manifest-rustc-${host}"
    '';
  });
  rustPlatform = makeRustPlatform {
    cargo = rust;
    rustc = rust;
  };
in
rustPlatform.buildRustPackage {
  pname = "blaze";
  version = "0.20261028.0";

  src = fetchFromGitHub {
    owner = "indexable-inc";
    repo = "blaze";
    inherit rev;
    hash = "sha256-lbFj9EvdxVe0TQbJv1Jc0sC4tAHmyFOwKKYHYy4E4os=";
  };
  cargoHash = "sha256-6b8PVP0xbyMMcRKST7YBxDiuyHPGanyNgbqWdZbwyN4=";

  # Native Cranelift and WASI proc macros, without the dist profile's PGO and LLVM.
  cargoBuildFlags = [
    "-p"
    "blaze-engine"
  ];
  BLAZE_GIT_SHA = builtins.substring 0 7 rev;
  nativeBuildInputs = [ makeWrapper ];
  # Upstream's sandbox tests need user namespaces inside the build sandbox.
  doCheck = false;

  # The launcher finds its helpers beside itself. Only blaze belongs on
  # the user's PATH; keep its nightly and C linker local to the wrapper.
  installPhase = ''
    runHook preInstall
    install -Dt "$out/libexec/blaze" target/${host}/release/{blaze,blaze-engine,blaze-rustc}
    # Blaze looks under RUSTUP_HOME before downloading its own toolchain.
    mkdir -p "$out/libexec/rustup/toolchains"
    ln -s ${rust} "$out/libexec/rustup/toolchains/nightly-${date}-${host}"
    # Blaze's WASM backend fails on pear_codegen (indexable-inc/blaze#1486).
    # With the server off, rustc compiles build scripts and proc macros at load time.
    makeWrapper "$out/libexec/blaze/blaze" "$out/bin/blaze" \
      --set RUSTUP_HOME "$out/libexec/rustup" \
      --set-default BLAZE_PROC_MACRO_SERVER off \
      --prefix PATH : ${rust}/bin:${stdenv.cc}/bin
    runHook postInstall
  '';

  meta = {
    description = "Incremental Rust compiler and build tool for Cargo projects";
    homepage = "https://ix.dev/blaze/";
    changelog = "https://github.com/indexable-inc/blaze/blob/${rev}/CHANGELOG.md";
    license = with lib.licenses; [
      mit
      asl20
    ];
    mainProgram = "blaze";
    platforms = [ "x86_64-linux" ];
  };
}
