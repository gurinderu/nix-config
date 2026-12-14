# Ubuntu 24.04 restricts unprivileged user namespaces. blaze-engine forks
# the sandbox before running build scripts, so it needs the exception, not
# the launcher or the build scripts themselves.
{
  blaze,
  config,
  lib,
  pkgs,
  ...
}:
let
  # Keep the name stable across upgrades: -r replaces the old attachment.
  profile = pkgs.writeText "blaze-ra-jit" ''
    abi <abi/4.0>,

    profile blaze-ra-jit ${blaze}/libexec/blaze/blaze-engine flags=(unconfined) {
      userns,
    }
  '';
in
{
  systemd.services.blaze-apparmor = {
    description = "Allow blaze-engine to create build script sandboxes";
    wantedBy = [ "multi-user.target" ];
    after = [ "apparmor.service" ];
    environment.PATH = lib.mkForce config.cloudVm.servicePath;
    serviceConfig = {
      Type = "oneshot";
      # The profile's store path changes the unit on every Blaze update.
      ExecStart = "/usr/sbin/apparmor_parser -r -K ${profile}";
    };
  };
}
