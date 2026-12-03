# Local coding agents: hydro-project's infinity (pkgs/infinity), backed by
# huihui-ai's abliterated (refusal-removed) Inkling 2 Mini from Thinking
# Machines, a 26.4B looped MoE (128 experts, 8 per token, 3.4B active; its
# middle 12 of 24 layers run three times, ~5.4B effective), served by
# llama.cpp on this machine — no cloud model involved. The machine runs
# nothing else heavy: the GitHub Actions runner microVMs it used to host are
# gone, and their RAM went to the model.
#
#   llama-cpp.service              llama-server, 127.0.0.1:18101, alias
#                                  "local", Vulkan on the Arc iGPU
#   infinity-daemon.service        `infinity daemon` as the `agent` user:
#                                  /var/lib/agent/.infinity/daemon.sock,
#                                  WebSocket on 127.0.0.1:18102
#     └─ spawns, per ~/.infinity/providers.json, the "local" provider
#        (infinity-provider-openai-compat → llama-server's /v1 Chat API)
#     └─ spawns, per ~/.infinity/rap.json, sandbox-local (file/git/shell
#        tools, writes confined with bubblewrap) and rap-steering-server
#        (hands the model ~/AGENTS.md, the standing rules below)
#
# Isolation. The model writes and runs code, so it gets nothing of 0xff's:
# a system user with its own home (/var/lib/agent), a hardened system unit
# (no /home, no devices, no control sockets, no new privileges), and
# iptables owner rules that keep it off the laptop's own ports (llama-server
# excepted), the tailnet and host podman/libvirt networks;
# the LAN is an option (thinkpad.localAgents.allowLan). sandbox-local's own
# bwrap (`--ro-bind / /`) only adds write confinement on top of that.
#
# Use, as 0xff:
#   agent-import ~/src/foo        copy the repo in (git bundle; no hooks,
#                                 config or hardlinks shared)
#   agents foo                    infinity TUI in /var/lib/agent/work/foo
#   agents .                      the same for the current directory, imported
#                                 on first use (any folder; a non-git one
#                                 is copied, results stay with the agent)
#   agents foo -H "task"          headless
#   agent-fetch foo               (inside ~/src/foo) fetch the agent's
#                                 branches as agent-foo/*, then review
# sandbox-local's tools work only after the agent calls `clone_repo` on the
# project (it then edits a git worktree); ~/AGENTS.md (`agentRules`) spells
# that out for every session, but a small local model may still need it in
# the task. Logs: /var/lib/agent/.infinity/daemon.log,
# `journalctl -u infinity-daemon -u llama-cpp`.
#
# The two JSON files are store symlinks, so `infinity rap install --user` /
# `infinity provider install` cannot edit them; add entries here instead.
#
# The model comes from the store (fetchurl, ~17.6 GB, pinned to an HF
# commit): the imatrix IQ4_NL from huihui-ai/Huihui-Inkling-2-Mini-abliterated-GGUF
# (Apache-2.0, like the base), text only (the vision projector is left out).
# Only layers 8-12 are ablated, and their experts are left untouched.
# Abliteration strips the refusals, not just the safety prose; huihui-ai
# warns its output is unfiltered — it is for this machine's own security
# work. The model card itself warns that the model can loop in its reasoning
# and take destructive actions without asking, which the isolation below
# and the output cap in `providers` are for.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.thinkpad.localAgents;

  llamaPort = 18101;
  wsPort = 18102;

  infinity = pkgs.callPackage ../../pkgs/infinity { };

  # Why this file: Mesa gives the Arc iGPU a Vulkan heap of 3/4 of RAM, 23830
  # MiB here (llama-server's startup log), and layers left on the CPU cost
  # far more speed than a larger quant gains. The repo's ggml-org/ directory
  # holds ggml-org's conversions, laid out for mainline llama.cpp's
  # inkling2_loop; its unsloth/ files target unsloth's fork. Of those,
  # IQ4_NL (16811 MiB: imatrix 4-bit experts in layers 0-19, everything else
  # Q8_0) leaves ~6.8 GiB of the heap for the KV cache and compute buffers;
  # Q8_0 (26531 MiB) alone would not fit. NVFP4 is the same size and keeps
  # the original FP4 experts, a little closer to BF16 on ggml-org's card (KL
  # divergence 0.0029 against IQ4_NL's 0.0095): the one to try if this one
  # disappoints.
  model = pkgs.fetchurl {
    url = "https://huggingface.co/huihui-ai/Huihui-Inkling-2-Mini-abliterated-GGUF/resolve/6d8e0e402357e249dca44ff401f6aac1a0bda256/ggml-org/Huihui-Inkling-2-Mini-abliterated-IQ4_NL.gguf";
    # Equals the file's LFS sha256 on HF.
    hash = "sha256-pKZIV7nkriUZ3myDSbFiiUubYjw1RTOZ9ymBhgKxPsM=";
  };

  # Per agent: what infinity is told, so compaction keeps each agent within
  # it. llama-server gets one slot per concurrent agent (parent plus
  # spawn_thread children) and room for all of them at full size. The loop
  # makes 48 cache layers of the 24 (each pass over the core keeps its own),
  # all with 8 KV heads of 128. Only 8 of them attend globally (layers 5, 11,
  # 17, 23, and 11 and 17 twice more); a token costs them ~17 KB at q8_0, so
  # 2 x 32k is ~1.1 GiB. The other 40 slide a 1024-token window, capped at
  # 2560 cells for both agents together: ~0.2 GiB. The short-convolution
  # state is ~4 MiB per agent.
  contextSize = 32768;
  slots = 2;

  # The provider is configured by env; `env` keeps it a plain argv in
  # providers.json, independent of the daemon's environment.
  providers = {
    local.command = [
      "${pkgs.coreutils}/bin/env"
      "OPENAI_COMPAT_BASE_URL=http://127.0.0.1:${toString llamaPort}/v1"
      "OPENAI_COMPAT_MODEL=local"
      "OPENAI_COMPAT_CONTEXT=${toString contextSize}"
      # Inkling reasons before answering (at its template's default effort,
      # "high"), and the reasoning counts against this; the provider's 4096
      # default cuts long turns off mid-thought. The cap also stops the
      # reasoning loops the model card warns of, which it advises limiting
      # output tokens for.
      "OPENAI_COMPAT_MAX_OUTPUT=8192"
      "OPENAI_COMPAT_DISPLAY=Inkling-2-Mini abliterated (local)"
      "${infinity}/bin/infinity-provider-openai-compat"
    ];
  };
  rap.tool_sets = [
    {
      type = "toolset_command";
      command = "${infinity}/bin/sandbox-local";
    }
    # list_steering / load_steering. infinity's built-in system prompt
    # (crates/infinity-agent-core/src/default_prompt.md, "Steering Files")
    # tells the model to call list_steering first and read AGENTS.md and the
    # like; without this server that tool does not exist. It lists those
    # files in the project root it is given and in $HOME.
    {
      type = "toolset_command";
      command = "${infinity}/bin/rap-steering-server";
    }
  ];

  # Standing rules for every session in every workspace, as ~/AGENTS.md
  # (tmpfiles below). infinity has no setting for its system prompt (the
  # daemon's extra part is fixed: cwd and set_title, rap_servers.rs); the
  # steering server is its way in, and $HOME is the one place it reads for
  # all projects, so workspaces made later by `agents .` get it too and
  # nothing is added to the user's repos (which agent-fetch would bring
  # back). It reaches the model only when the model calls list_steering and
  # load_steering, as its system prompt says to; nothing forces it.
  #
  # Why these rules: writes into the original workspace (an absolute path
  # under ${work}) fail with "Read-only file system" — sandbox-local's bwrap
  # binds only the worktree and $TMPDIR writable. After every command it
  # commits the whole worktree (`git add -A`, amend) onto the sandbox's
  # branch, which agent-fetch brings back; hence scratch goes to $TMPDIR.
  agentRules = ''
    # Rules for every task on this machine

    1. Start by calling `clone_repo` with the user's working directory
       (given in the system prompt, under ${work}/). It makes your
       sandbox: a git worktree of the project. `execute_command`,
       `read_file`, `edit_file`, `create_file` and `grep` then work in it.
    2. Every command starts in the sandbox root. Write files with relative
       paths, e.g. `dns/a-records.txt`. If you need an absolute path, take
       it from `pwd`.
    3. The project directory itself (${work}/<project>) is read-only.
       Writing there by its absolute path, or after `cd` into it, fails
       with "Read-only file system". On that error, write the same file by
       a relative path instead; do not retry the absolute one.
    4. Scratch files go to `$TMPDIR` (`/tmp` is not writable).
    5. No need to `git commit`: after each command everything in the
       sandbox is committed to your branch `sandbox-<thread id>`, which is
       what the user gets back. So keep only results in the sandbox. When
       done, call `describe_overall_changes`.
    6. Ask for `additional_permissions: ["write-orig"]` only if the task
       really needs the original project changed; the user must approve it.
    7. Use `open_sandbox_direct` only if `clone_repo` fails; there,
       commands cannot write project files.
  '';

  user = "agent";
  agentHome = "/var/lib/agent";
  work = "${agentHome}/work";
  systemctl = "${config.systemd.package}/bin/systemctl";

  # What the agents' shell commands get on PATH (plus the system profile).
  # Extend here; the agent user has no profile of its own.
  basePackages = with pkgs; [
    infinity
    git
    bubblewrap
    bash
    coreutils
    findutils
    diffutils
    gnugrep
    gnused
    gawk
    gnutar
    gzip
    xz
    patch
    which
    file
    less
    procps
    curl
    jq
    ripgrep
    fd
    gnumake
    gcc
    python3
  ];

  # Recon and assessment tools for the owner's authorized security work.
  pentestPackages = with pkgs; [
    # DNS / whois
    dnsutils # dig, host, nslookup
    whois
    dnsenum
    dnsrecon
    # Scanning. The unit has no raw sockets, so connect scans (-sT) only;
    # masscan is left out for that reason.
    nmap
    # Web
    ffuf
    gobuster
    nikto
    whatweb
    sqlmap
    testssl # testssl.sh
    nuclei
    httpx # projectdiscovery's HTTP prober, not the Python client
  ];

  agentPackages = basePackages ++ pentestPackages;
  agentPath = "${lib.makeBinPath agentPackages}:/run/current-system/sw/bin";

  gitconfig = pkgs.writeText "agent-gitconfig" ''
    [user]
      name = local agent
      email = agent@localhost
    [init]
      defaultBranch = main
  '';

  # Workspace names become directories under ${work}.
  checkName = ''
    case "$name" in
      "" | .* | *[!A-Za-z0-9._-]*)
        echo "bad workspace name '$name' (letters, digits, . _ -; no leading dot)" >&2
        exit 2
        ;;
    esac
  '';

  # The commands 0xff may run as the agent user (sudo rules below).
  # Each sets its own HOME and PATH: sudo resets the environment.
  #
  # The TUI. It refuses when the service is down: the CLI would otherwise
  # start a daemon itself, outside the unit's sandbox (still uid agent, so
  # the firewall rules hold, but none of the rest).
  tuiAsAgent = pkgs.writeShellScript "agent-tui" ''
    set -euo pipefail
    export HOME=${agentHome} PATH=${agentPath}
    name=''${1:-}
    ${checkName}
    shift
    case "''${1:-}" in
      daemon | restart | stop | update | acp)
        echo "agents: '$1' is not available here; the daemon is infinity-daemon.service" >&2
        exit 2
        ;;
    esac
    if ! ${systemctl} is-active --quiet infinity-daemon.service; then
      echo "agents: infinity-daemon.service is not running" >&2
      exit 1
    fi
    if [ ! -d ${work}/"$name" ]; then
      echo "agents: no workspace '$name'; make it with: agent-import <repo-path> $name" >&2
      echo "existing: $(ls ${work} 2>/dev/null | tr '\n' ' ')" >&2
      exit 1
    fi
    cd ${work}/"$name"
    exec ${infinity}/bin/infinity "$@"
  '';
  # A fresh repo from a bundle on stdin: branches and tags only, so nothing
  # of the source's config, hooks or object store comes along.
  importAsAgent = pkgs.writeShellScript "agent-import-inner" ''
    set -euo pipefail
    export HOME=${agentHome} PATH=${agentPath}
    umask 077
    # sudo keeps the caller's cwd, somewhere in 0xff's home that this user
    # cannot stat; git dies on it before reading the bundle.
    cd ${agentHome}
    name=''${1:-}
    branch=''${2:-}
    ${checkName}
    git check-ref-format --branch "$branch" >/dev/null
    dest=${work}/"$name"
    if [ -e "$dest" ]; then
      echo "agent-import: $dest exists" >&2
      exit 1
    fi
    tmp=$(mktemp -d -p ${agentHome})
    trap 'rm -rf "$tmp"' EXIT
    cat >"$tmp/in.bundle"
    git init -q -b "$branch" "$dest"
    git -C "$dest" fetch -q --update-head-ok "$tmp/in.bundle" \
      '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'
    git -C "$dest" reset -q --hard
  '';
  # A plain directory (not a git repo) as a tar on stdin, for `agents .`:
  # unpacked as the agent's own files and committed, so the agent still works
  # in a git repo (sandbox-local's clone_repo needs one).
  importDirAsAgent = pkgs.writeShellScript "agent-import-dir-inner" ''
    set -euo pipefail
    export HOME=${agentHome} PATH=${agentPath}
    umask 077
    cd ${agentHome}
    name=''${1:-}
    ${checkName}
    dest=${work}/"$name"
    if [ -e "$dest" ]; then
      echo "agent-import: $dest exists" >&2
      exit 1
    fi
    mkdir "$dest"
    ${pkgs.gnutar}/bin/tar -x --no-same-owner --no-same-permissions -C "$dest"
    git init -q -b main "$dest"
    git -C "$dest" add -A
    git -C "$dest" -c user.name=agent -c user.email=agent@localhost \
      commit -q --allow-empty -m "Import"
  '';
  # Exit 0 when the workspace exists.
  hasAsAgent = pkgs.writeShellScript "agent-has-inner" ''
    set -euo pipefail
    name=''${1:-}
    ${checkName}
    test -d ${work}/"$name"
  '';
  # The workspace's branches and tags as a bundle on stdout.
  exportAsAgent = pkgs.writeShellScript "agent-export-inner" ''
    set -euo pipefail
    export HOME=${agentHome} PATH=${agentPath}
    name=''${1:-}
    ${checkName}
    cd ${work}/"$name"
    exec git bundle create -q - --branches --tags
  '';

  # 0xff's side. Results come back as a bundle too, so 0xff's git never
  # opens the agent's repository (its config, hooks and attributes are the
  # agent's to write) and no safe.directory exception is needed.
  agentCommands = [
    # `agents .` (or bare `agents`) works on the current directory: its
    # workspace is named after the directory and imported on first use, a
    # git repo as with agent-import (committed state), anything else as a
    # copy of its files. Later runs reopen that workspace as it is.
    (pkgs.writeShellScriptBin "agents" ''
      set -euo pipefail
      sudo=/run/wrappers/bin/sudo
      if [ $# -eq 0 ] || [ "$1" = . ]; then
        [ $# -gt 0 ] && shift
        name=$(basename "$PWD" | tr -c 'A-Za-z0-9._\n-' - | sed 's/^\.*//')
        if ! $sudo -u ${user} ${hasAsAgent} "$name"; then
          if ${pkgs.git}/bin/git rev-parse --git-dir >/dev/null 2>&1; then
            agent-import . "$name"
          else
            ${pkgs.gnutar}/bin/tar -c -C "$PWD" . | $sudo -u ${user} ${importDirAsAgent} "$name"
            echo "copied $PWD as ${work}/$name"
          fi
        fi
        set -- "$name" "$@"
      fi
      exec $sudo -u ${user} ${tuiAsAgent} "$@"
    '')
    (pkgs.writeShellScriptBin "agent-import" ''
      set -euo pipefail
      if [ $# -lt 1 ] || [ $# -gt 2 ]; then
        echo "usage: agent-import <repo-path> [workspace-name]" >&2
        exit 2
      fi
      top=$(${pkgs.git}/bin/git -C "$1" rev-parse --show-toplevel)
      name=''${2:-$(basename "$top")}
      if ! branch=$(${pkgs.git}/bin/git -C "$top" symbolic-ref --short -q HEAD); then
        echo "agent-import: $top has a detached HEAD; check out a branch first" >&2
        exit 1
      fi
      ${pkgs.git}/bin/git -C "$top" bundle create -q - --branches --tags \
        | /run/wrappers/bin/sudo -u ${user} ${importAsAgent} "$name" "$branch"
      echo "imported $top ($branch, committed state only) as ${work}/$name"
      echo "next: agents $name"
    '')
    (pkgs.writeShellScriptBin "agent-fetch" ''
      set -euo pipefail
      if [ $# -ne 1 ]; then
        echo "usage: agent-fetch <workspace>   (run inside your own repo)" >&2
        exit 2
      fi
      name=$1
      ${pkgs.git}/bin/git rev-parse --git-dir >/dev/null
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      /run/wrappers/bin/sudo -u ${user} ${exportAsAgent} "$name" >"$tmp/agent.bundle"
      ${pkgs.git}/bin/git -c fetch.fsckObjects=true fetch --no-tags --prune \
        "$tmp/agent.bundle" "+refs/heads/*:refs/remotes/agent-$name/*"
      ${pkgs.git}/bin/git branch -r --list "agent-$name/*"
      echo "review: git log -p HEAD..agent-$name/<branch>   (read it before building or running it)"
    '')
  ];

  # Firewall. Everything the agent user sends passes agent-out (OUTPUT,
  # owner match: before routing into sing-box's TUN, on the original
  # destination). Talking to the laptop itself is the subtle part: the
  # daemon reaches its own tool servers and callbacks over 127.0.0.1 on
  # random ports, so loopback cannot simply be closed. Instead TCP to any
  # local address is allowed but conn-marked, and agent-reply drops the
  # answer to a marked connection unless an agent socket sends it: the
  # agent completes handshakes only with its own listeners. A connect to
  # another user's port (sshd, a dev server, the infinity WebSocket of some
  # other daemon) hangs until it times out. UDP and the rest to local
  # addresses is dropped outright. llama-server is the one exception.
  mark = "0x1000000"; # bit 24: clear of tailscale (0xff0000), podman, sing-box marks
  ipt = "iptables -w";
  ip6t = "ip6tables -w";
  fakeipRange = (import ../../users/gurinderu/fakeip-range.nix).range;
  localTcp = [
    "-p tcp -m addrtype --dst-type LOCAL -j CONNMARK --set-xmark ${mark}/${mark}"
    "-p tcp -m addrtype --dst-type LOCAL -j RETURN"
    "-m addrtype --dst-type LOCAL -j DROP"
  ];
  agentOut4 = [
    # The agent answering a connection someone else opened.
    "-m conntrack --ctdir REPLY -j RETURN"
    "-d 127.0.0.1 -p tcp --dport ${toString llamaPort} -j RETURN"
    # Tailscale's MagicDNS resolver (resolv.conf points at it), DNS only.
    "-d 100.100.100.100 -p udp --dport 53 -j RETURN"
    "-d 100.100.100.100 -p tcp --dport 53 -j RETURN"
    # Tailnet (NetBird's peer range is inside it too).
    "-d 100.64.0.0/10 -j DROP"
    # Host podman networks (configuration.nix); libvirt's default NAT network.
    "-d 10.88.0.0/15 -j DROP"
    "-d 192.168.122.0/24 -j DROP"
  ]
  ++ localTcp
  ++ lib.optionals (!cfg.allowLan) [
    # Every proxied hostname resolves into the fakeip pool (172.24.0.0/14).
    "-d ${fakeipRange} -j RETURN"
    # DNS to the LAN resolver; sing-box hijacks it anyway.
    "-p udp --dport 53 -j RETURN"
    "-p tcp --dport 53 -j RETURN"
    "-d 0.0.0.0/8 -j DROP"
    "-d 10.0.0.0/8 -j DROP"
    "-d 169.254.0.0/16 -j DROP"
    "-d 172.16.0.0/12 -j DROP"
    "-d 192.168.0.0/16 -j DROP"
    "-d 224.0.0.0/3 -j DROP"
  ];
  agentOut6 = [
    "-m conntrack --ctdir REPLY -j RETURN"
    "-d fd7a:115c:a1e0::/48 -j DROP"
  ]
  ++ localTcp
  ++ lib.optionals (!cfg.allowLan) [
    "-p udp --dport 53 -j RETURN"
    "-p tcp --dport 53 -j RETURN"
    "-d fc00::/7 -j DROP"
    "-d fe80::/10 -j DROP"
    "-d ff00::/8 -j DROP"
  ];
  agentReply = [
    "-m owner --uid-owner ${user} -j RETURN"
    # The kernel's RST for a closed port: refuse fast instead of hanging.
    "-p tcp --tcp-flags RST RST -j RETURN"
    "-j DROP"
  ];
  jumps = [
    "-m owner --uid-owner ${user} -j agent-out"
    "-m connmark --mark ${mark}/${mark} -m conntrack --ctdir REPLY -j agent-reply"
  ];
  # Fail closed: while the firewall is down (its stop commands below), the
  # agent user sends nothing at all; infinity-daemon stops with the firewall
  # anyway (requires=), this covers stray processes.
  stopGuard = "-m owner --uid-owner ${user} -m comment --comment agent-stopped -j DROP";
  chainsFor =
    cmd: out:
    ''
      ${cmd} -N agent-out 2>/dev/null || ${cmd} -F agent-out
      ${cmd} -N agent-reply 2>/dev/null || ${cmd} -F agent-reply
    ''
    + lib.concatMapStrings (r: "${cmd} -A agent-out ${r}\n") out
    + lib.concatMapStrings (r: "${cmd} -A agent-reply ${r}\n") agentReply
    + lib.concatMapStrings (j: "${cmd} -C OUTPUT ${j} 2>/dev/null || ${cmd} -I OUTPUT 1 ${j}\n") jumps
    + "while ${cmd} -D OUTPUT ${stopGuard} 2>/dev/null; do :; done\n";
  teardownFor =
    cmd:
    ''
      ${cmd} -C OUTPUT ${stopGuard} 2>/dev/null || ${cmd} -I OUTPUT 1 ${stopGuard}
    ''
    + lib.concatMapStrings (j: "${cmd} -D OUTPUT ${j} 2>/dev/null || true\n") jumps
    + ''
      ${cmd} -F agent-out 2>/dev/null || true
      ${cmd} -X agent-out 2>/dev/null || true
      ${cmd} -F agent-reply 2>/dev/null || true
      ${cmd} -X agent-reply 2>/dev/null || true
    '';
in
{
  options.thinkpad.localAgents.allowLan = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Let the agent user reach the LAN (RFC 1918, link-local, ULA, multicast).
      Off, it gets the internet (through sing-box) and DNS only. The tailnet,
      host podman/libvirt networks and the laptop's own ports
      stay closed either way.
    '';
  };

  config = {
    services.llama-cpp = {
      enable = true;
      # Vulkan reaches the Arc iGPU through Mesa's ANV driver, provided by
      # hardware.graphics (configuration.nix). The module already sets
      # PrivateDevices = false for GPU access, and /dev/dri/renderD128 is
      # world-accessible, so the DynamicUser needs no extra group.
      #
      # Stable's llama.cpp (b9190) predates the inkling2_loop architecture
      # (ggml-org/llama.cpp#32694 and its fixes #32704, #32799); unstable's
      # recipe at v1.1.0 has all three. It is built with stable pkgs, as
      # jetbrains-toolbox is in configuration.nix, so no second nixpkgs
      # instance comes along. Back to pkgs.llama-cpp once the stable channel
      # carries v1.1.0 or later.
      package = pkgs.callPackage "${inputs.nixpkgs-unstable}/pkgs/by-name/ll/llama-cpp/package.nix" {
        vulkanSupport = true;
      };
      host = "127.0.0.1";
      port = llamaPort;
      inherit model;
      extraFlags = [
        "--alias"
        "local"
        # The GGUF's Inkling chat template, which carries tool calling;
        # llama.cpp's Inkling parser (common/parsers/inkling.cpp) turns its
        # <|content_invoke_tool_json|> blocks back into OpenAI tool_calls and
        # its thinking blocks into reasoning_content.
        "--jinja"
        "--ctx-size"
        (toString (slots * contextSize))
        "--n-gpu-layers"
        "99"
        # Concurrent agents share one KV pool, so a busy slot can use idle
        # slots' space instead of each getting a fixed half.
        "--parallel"
        (toString slots)
        "--kv-unified"
        # q8_0 KV needs flash attention; it halves the cache (f16 would be
        # ~2.4 GiB at 64k), which counts inside a 23.3 GiB GPU heap that also
        # holds ~16.4 GiB of weights. Vulkan's flash attention takes q8_0 K/V
        # for this model too, but not Inkling's relative-position bias as an
        # index, so llama.cpp expands that into a dense mask per head, sized
        # by the ubatch (below).
        "--flash-attn"
        "on"
        "--cache-type-k"
        "q8_0"
        "--cache-type-v"
        "q8_0"
        # Upstream's sampling: temperature 1.0 in Thinking Machines'
        # generation_config.json, and 1.0 / top-p 1.0 / top-k 0 / min-p 0 in
        # Unsloth's Inkling 2 Mini guide (unsloth.ai/docs/models/inkling-2-mini)
        # — plain sampling from the full distribution. Set here because the
        # GGUF's own defaults, which llama-server would otherwise apply, say
        # top-k 50, which neither source does. Requests that set their own
        # values override these.
        "--temp"
        "1.0"
        "--top-p"
        "1.0"
        "--top-k"
        "0"
        "--min-p"
        "0"
        # At the default 512-token ubatch that mask made a ~7.0 GB compute
        # buffer at 64k, and startup failed out of device memory on the Arc;
        # llama-fit-params on the laptop fits 256. If it still fails at run
        # time, 128 is the fallback.
        "--ubatch-size"
        "256"
        # The P-cores; with every layer offloaded the CPU mostly waits anyway.
        "--threads"
        "6"
      ];
    };
    # Mesa's shader cache otherwise falls back to the DynamicUser's home, "/"
    # (read-only), and every start recompiles the Vulkan pipelines. The
    # module's CacheDirectory gives /var/cache/llama-cpp.
    systemd.services.llama-cpp.environment.XDG_CACHE_HOME = "/var/cache/llama-cpp";

    users.users.${user} = {
      isSystemUser = true;
      group = user;
      home = agentHome;
      createHome = true;
      homeMode = "700";
    };
    users.groups.${user} = { };

    # The CLI finds the daemon at $HOME/.infinity/daemon.sock (no option), so
    # the TUI runs as the agent user too, via sudo. use_pty (sudo's default
    # since 1.9.14, pinned here) gives it a fresh pty: the agent's processes
    # never hold 0xff's terminal, so TIOCSTI cannot type into 0xff's shell.
    security.sudo.extraRules = [
      {
        users = [ "0xff" ];
        runAs = user;
        commands =
          map
            (c: {
              command = "${c}";
              options = [ "NOPASSWD" ];
            })
            [
              tuiAsAgent
              importAsAgent
              importDirAsAgent
              hasAsAgent
              exportAsAgent
            ];
      }
    ];
    security.sudo.extraConfig = ''
      Defaults>${user} use_pty
    '';
    # And no TIOCSTI on any tty that is not the caller's controlling one.
    boot.kernel.sysctl."dev.tty.legacy_tiocsti" = 0;

    systemd.tmpfiles.settings."10-agent" = {
      ${work}.d = {
        inherit user;
        group = user;
        mode = "0700";
      };
      "${agentHome}/.infinity".d = {
        inherit user;
        group = user;
        mode = "0700";
      };
      "${agentHome}/.infinity/providers.json"."L+".argument = "${pkgs.writeText "providers.json" (
        builtins.toJSON providers
      )}";
      "${agentHome}/.infinity/rap.json"."L+".argument = "${pkgs.writeText "rap.json" (
        builtins.toJSON rap
      )}";
      "${agentHome}/.gitconfig"."L+".argument = "${gitconfig}";
      # A real file, rewritten on every tmpfiles run: the steering server
      # skips anything that resolves outside $HOME, a store symlink too.
      "${agentHome}/AGENTS.md"."f+" = {
        inherit user;
        group = user;
        mode = "0400";
        argument = agentRules;
      };
    };

    systemd.services.infinity-daemon = {
      description = "Infinity coding-agent daemon (local Inkling 2 Mini model)";
      wantedBy = [ "multi-user.target" ];
      # The owner rules are its network policy: no firewall, no daemon.
      requires = [ "firewall.service" ];
      wants = [ "network-online.target" ];
      after = [
        "firewall.service"
        "network-online.target"
        "llama-cpp.service"
      ];
      path = agentPackages ++ [ "/run/current-system/sw" ];
      environment = {
        HOME = agentHome;
        SHELL = "${pkgs.bash}/bin/bash";
        INFINITY_WS_PORT = toString wsPort;
        INFINITY_WS_BIND = "127.0.0.1";
        RUST_LOG = "info";
      };
      serviceConfig = {
        ExecStart = "${infinity}/bin/infinity daemon";
        User = user;
        Group = user;
        # The CLI's own ./.infinity lands in the workspace it runs in.
        WorkingDirectory = agentHome;
        StateDirectory = "agent";
        StateDirectoryMode = "0700";
        UMask = "0077";
        Restart = "always";
        RestartSec = 5;

        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        # Other users' processes (and their command lines) are invisible.
        ProtectProc = "invisible";
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictSUIDSGID = true;
        RestrictRealtime = true;
        LockPersonality = true;
        RemoveIPC = true;
        SystemCallArchitectures = "native";
        # sandbox-local's bwrap is unprivileged (no setuid on NixOS): it
        # unshares a user and a mount namespace and nothing else, and
        # bind-mounts /proc rather than mounting a new one, so the Protect*
        # mounts above do not trip it. No SystemCallFilter: bwrap needs mount,
        # pivot_root and unshare, which @system-service leaves out.
        RestrictNamespaces = [
          "user"
          "mnt"
        ];
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];
        # World-reachable control sockets and state. Most are root- or
        # group-only already; hidden regardless. "-": absent paths are fine.
        # The nix daemon is here because builds run as nixbld, outside the
        # agent user's firewall rules (fixed-output fetches reach the LAN).
        InaccessiblePaths = map (p: "-${p}") [
          "/run/tailscale"
          "/var/lib/tailscale"
          "/run/podman"
          "/run/docker.sock"
          "/run/libvirt"
          "/var/lib/libvirt"
          "/run/dbus/system_bus_socket"
          "/run/secrets"
          "/run/secrets.d"
          "/var/lib/sing-box"
          "/etc/ssh"
          "/nix/var/nix/daemon-socket"
        ];
      };
    };

    networking.firewall.extraCommands = chainsFor ipt agentOut4 + chainsFor ip6t agentOut6;
    networking.firewall.extraStopCommands = teardownFor ipt + teardownFor ip6t;

    home-manager.users."0xff".home.packages = agentCommands;
  };
}
