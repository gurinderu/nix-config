# Token for the Fluence cargo registry (kellnr at crates.cloudless.dev). The
# work repos declare it as `[registries.fluence]` with credential-provider
# `cargo:token` in their own .cargo/config.toml; that provider reads the token
# from ~/.cargo/credentials.toml (or CARGO_REGISTRIES_FLUENCE_TOKEN).
#
# The token sits sops-encrypted in secrets/cloud-vm.yaml (key
# cargo_fluence_token); sops-nix (set up in ./mesh-ca.nix) renders
# credentials.toml from it under ~/.config/sops-nix/secrets/rendered, and
# ~/.cargo/credentials.toml links there. The link is read-only, so `cargo
# login` / `cargo logout` fail by design: change the token with `sops set`.
#
# Check: `cargo search --registry fluence <crate>` from a repo that declares
# the registry.
{ config, ... }:
{
  sops.secrets.cargo_fluence_token = { };

  sops.templates."cargo-credentials.toml".content = ''
    [registries.fluence]
    token = "${config.sops.placeholder.cargo_fluence_token}"
  '';

  home.file.".cargo/credentials.toml".source =
    config.lib.file.mkOutOfStoreSymlink
      config.sops.templates."cargo-credentials.toml".path;
}
