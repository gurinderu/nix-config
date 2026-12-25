# OpenCode's global config (~/.config/opencode/opencode.json), managed from
# this repo: the config itself (providers, models, agents, plugins, …) is
# ./opencode.json.in, byte for byte the old hand-written file except for the
# secret placeholders and the craft plugin version (read from the
# `craft-opencode` flake input, so `nix flake update` bumps it). The provider
# base URLs and API keys are secrets: they sit sops-encrypted in
# secrets/cloud-vm.yaml (keys meridian_base_url, meridian_api_key,
# fluence_base_url, fluence_api_key; recipients in .sops.yaml) and sops-nix
# substitutes them at activation.
#
# sops-nix is set up in ./mesh-ca.nix; the template renders under
# ~/.config/sops-nix/secrets/rendered and the config links there (out of
# store, since the rendered file appears only at activation). The link is
# read-only by design: edit ./opencode.json.in and switch instead of editing
# ~/.config/opencode/opencode.json in place. Other files in that directory
# (plugins/, agents/, *.key) stay unmanaged.
#
# Check: `opencode models` lists both providers; then
# `opencode run -m meridian/claude-haiku-5-5 'Reply with exactly: OK'`.
{ config, inputs, ... }:
let
  craftOpencodeVersion =
    (builtins.fromJSON (builtins.readFile "${inputs.craft-opencode}/package.json")).version;
in
{
  sops.secrets = {
    meridian_base_url = { };
    meridian_api_key = { };
    fluence_base_url = { };
    fluence_api_key = { };
  };

  sops.templates."opencode.json".content =
    builtins.replaceStrings
      [
        "@@meridian_base_url@@"
        "@@meridian_api_key@@"
        "@@fluence_base_url@@"
        "@@fluence_api_key@@"
        "@@craft_opencode_version@@"
      ]
      [
        config.sops.placeholder.meridian_base_url
        config.sops.placeholder.meridian_api_key
        config.sops.placeholder.fluence_base_url
        config.sops.placeholder.fluence_api_key
        craftOpencodeVersion
      ]
      (builtins.readFile ./opencode.json.in);

  # force: the first switch replaces the hand-written file (backed up by hand
  # beforehand, see the deploy notes); after that the target is our symlink.
  home.file.".config/opencode/opencode.json" = {
    force = true;
    source = config.lib.file.mkOutOfStoreSymlink config.sops.templates."opencode.json".path;
  };
}
