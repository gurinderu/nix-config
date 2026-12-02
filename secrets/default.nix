# Which sops file each host module reads. Layout and recipients: README
# "Secrets" and .sops.yaml.
#
#   shared.yaml    sing-box VLESS credentials        gurinderu + thinkpad
#   mac.yaml       SSH keys                          gurinderu only
#   cloud-vm.yaml  mesh root CA, tailscale OAuth,    gurinderu + cloud-vm-1/2
#                  Fluence cargo registry token
{
  shared = ./shared.yaml;
  mac = ./mac.yaml;
  cloud-vm = ./cloud-vm.yaml;
}
